#include "hudless.h"

#include <algorithm>
#include <cstdlib>
#include <mutex>
#include <utility>

#include "il2cpp_api.h"
#include "inline_hook.h"
#include "log.h"

using Microsoft::WRL::ComPtr;

namespace sfg {

namespace {

constexpr int kEventId = 0x5346;  // only for a debugger; Unity passes it through

using UnityEventAndData = void (*)(int eventId, void* data);
// CommandBuffer.IssuePluginEventAndDataInternal(IntPtr callback, int eventID, IntPtr data)
using IssueEventFn = void (*)(void* commandBuffer, void* callback, int eventId, void* data);
// this, SetFinalTargetPassData, RenderGraphContext, MethodInfo.
using FinalTargetPassFn = void (*)(void*, void*, void*, const void*);

std::mutex g_sink_mu;
HudlessSink* g_sink = nullptr;
std::mutex g_counts_mu;
HudlessCounts g_counts;
InlineHook* g_hook = nullptr;
bool g_installed = false;
IssueEventFn g_issue = nullptr;
int g_context_cmd = -1;  // RenderGraphContext.cmd

void OnPluginEvent(int, void*) {
    try {
        std::string why;
        bool sink = false;
        HudlessResult result = HudlessResult::Refused;
        {
            std::lock_guard<std::mutex> lock(g_sink_mu);
            sink = g_sink != nullptr;
            if (sink) result = g_sink->OnBeforeInterface(&why);
        }
        std::lock_guard<std::mutex> lock(g_counts_mu);
        ++g_counts.events;
        if (!sink) {
            ++g_counts.noSink;
            return;
        }
        switch (result) {
            case HudlessResult::Picture: ++g_counts.pictures; return;
            case HudlessResult::NoFrame: ++g_counts.noFrame; return;
            case HudlessResult::OtherTarget: ++g_counts.otherTarget; break;
            case HudlessResult::Refused: ++g_counts.refused; break;
        }
        g_counts.why = why;
    } catch (...) {
    }
}

void CountPass(bool command) {
    std::lock_guard<std::mutex> lock(g_counts_mu);
    ++g_counts.passes;
    if (!command) ++g_counts.noCommand;
}

void DetourFinalTargetPass(void* self, void* data, void* context, const void* method) {
    reinterpret_cast<FinalTargetPassFn>(g_hook->Original())(self, data, context, method);
    void* cmd = nullptr;
    const bool command = g_issue && SafeReadAt(context, g_context_cmd, &cmd) && cmd;
    CountPass(command);
    if (command) {
        const UnityEventAndData callback = &OnPluginEvent;
        g_issue(cmd, reinterpret_cast<void*>(callback), kEventId, nullptr);
    }
}

DXGI_FORMAT Family(DXGI_FORMAT f) {
    switch (f) {
        case DXGI_FORMAT_R8G8B8A8_TYPELESS:
        case DXGI_FORMAT_R8G8B8A8_UNORM:
        case DXGI_FORMAT_R8G8B8A8_UNORM_SRGB:
            return DXGI_FORMAT_R8G8B8A8_UNORM;
        case DXGI_FORMAT_B8G8R8A8_TYPELESS:
        case DXGI_FORMAT_B8G8R8A8_UNORM:
        case DXGI_FORMAT_B8G8R8A8_UNORM_SRGB:
            return DXGI_FORMAT_B8G8R8A8_UNORM;
        default:
            return DXGI_FORMAT_UNKNOWN;
    }
}

}  // namespace

bool InstallHudlessEvent(std::string* error) {
    if (g_installed) return true;
    const Il2CppApi& api = Il2CppApi::Get();
    Il2CppClass* lambdas = api.FindClass("UnityEngine.Rendering.HighDefinition", "HDRenderPipeline", "<>c", error);
    if (!lambdas) return false;
    MethodSpec pass;
    pass.name = "<SetFinalTarget>b__";  // the compiler numbers it
    pass.prefix = true;
    pass.params = {"UnityEngine.Rendering.HighDefinition.HDRenderPipeline.SetFinalTargetPassData",
                   "UnityEngine.Experimental.Rendering.RenderGraphModule.RenderGraphContext"};
    const Il2CppMethod* m = api.FindMethod(lambdas, pass, error);
    void* target = m ? api.MethodCode(m, error) : nullptr;
    if (!target) return false;
    Il2CppClass* context =
        api.FindClass("UnityEngine.Experimental.Rendering.RenderGraphModule", "RenderGraphContext", nullptr, error);
    g_context_cmd = context ? api.FieldOffset(context, "cmd", "UnityEngine.Rendering.CommandBuffer", error) : -1;
    if (g_context_cmd < 0) return false;
    g_issue = reinterpret_cast<IssueEventFn>(
        api.ResolveIcall("UnityEngine.Rendering.CommandBuffer::IssuePluginEventAndDataInternal"));
    if (!g_issue) {
        if (error) *error = "CommandBuffer.IssuePluginEventAndDataInternal not found";
        return false;
    }
    if (!g_hook) g_hook = new InlineHook();  // never destroyed, like the camera hook
    g_installed = g_hook->Install(target, reinterpret_cast<void*>(&DetourFinalTargetPass), error);
    if (g_installed)
        LOGI("hudless: the pipeline's last pass (SetFinalTarget) is hooked at GameAssembly.dll+0x%llX",
             static_cast<unsigned long long>(static_cast<uint8_t*>(target) - reinterpret_cast<uint8_t*>(api.Module())));
    return g_installed;
}

void RemoveHudlessEvent() {
    if (g_hook) g_hook->Remove();
    g_installed = false;
    g_issue = nullptr;
}

void SetHudlessSink(HudlessSink* sink) {
    std::lock_guard<std::mutex> lock(g_sink_mu);
    g_sink = sink;
}

HudlessCounts TakeHudlessCounts() {
    std::lock_guard<std::mutex> lock(g_counts_mu);
    HudlessCounts taken;
    std::swap(taken, g_counts);
    return taken;
}

ComPtr<ID3D11Texture2D> BoundBackBuffer(ID3D11DeviceContext* ctx, uint32_t width, uint32_t height, const void* backBuffer,
                                       bool* other, std::string* why) {
    *other = false;
    const auto refuse = [&](const std::string& text) {
        if (why) *why = text;
        return ComPtr<ID3D11Texture2D>();
    };
    ComPtr<ID3D11RenderTargetView> rtv;
    ctx->OMGetRenderTargets(1, &rtv, nullptr);
    if (!rtv) return refuse("no render target is bound after the pipeline's last pass");
    ComPtr<ID3D11Resource> resource;
    rtv->GetResource(&resource);
    ComPtr<ID3D11Texture2D> tex;
    *other = true;
    if (!resource || FAILED(resource.As(&tex))) return refuse("the render target is not a texture");
    D3D11_TEXTURE2D_DESC d{};
    tex->GetDesc(&d);
    if ((backBuffer && tex.Get() != backBuffer) || d.Width != width || d.Height != height || d.SampleDesc.Count != 1 || d.ArraySize != 1 ||
        Family(d.Format) == DXGI_FORMAT_UNKNOWN)
        return refuse("the render target is a texture of " + std::to_string(d.Width) + "x" +
                      std::to_string(d.Height) + " format " + std::to_string(static_cast<int>(d.Format)) + " with " +
                      std::to_string(d.SampleDesc.Count) + " samples, not the back buffer");
    *other = false;
    return tex;
}

void HudlessCheck::Reset() {
    pending_ = false;
    frames_ = 0;
    wrong_in_a_row_ = 0;
    wrong_ = false;
}

bool HudlessCheck::EnsureStaging(ID3D11Texture2D* like) {
    D3D11_TEXTURE2D_DESC d{};
    like->GetDesc(&d);
    if (staging_[0] && staging_[1] && width_ == d.Width && format_ == Family(d.Format)) return true;
    ComPtr<ID3D11Device> device;
    like->GetDevice(&device);
    D3D11_TEXTURE2D_DESC s{};
    s.Width = d.Width;
    s.Height = 3;
    s.MipLevels = s.ArraySize = 1;
    s.Format = Family(d.Format);
    s.SampleDesc.Count = 1;
    s.Usage = D3D11_USAGE_STAGING;
    s.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    for (auto& t : staging_)
        if (FAILED(device->CreateTexture2D(&s, nullptr, t.ReleaseAndGetAddressOf()))) return false;
    width_ = d.Width;
    format_ = s.Format;
    return true;
}

void HudlessCheck::Frame(ID3D11DeviceContext* ctx, ID3D11Texture2D* hudless, ID3D11Texture2D* presented) {
    if (wrong_ || pending_ || !hudless || !presented || ++frames_ < kEveryFrames) return;
    D3D11_TEXTURE2D_DESC a{}, b{};
    hudless->GetDesc(&a);
    presented->GetDesc(&b);
    if (a.Width != b.Width || a.Height != b.Height || Family(a.Format) != Family(b.Format) || a.Height < 4) return;
    if (!EnsureStaging(hudless)) return;
    frames_ = 0;
    ID3D11Texture2D* sources[2] = {hudless, presented};
    for (int s = 0; s < 2; ++s) {
        for (UINT row = 0; row < 3; ++row) {
            const UINT y = a.Height * (row + 1) / 4;
            const D3D11_BOX box{0, y, 0, a.Width, y + 1, 1};
            ctx->CopySubresourceRegion(staging_[s].Get(), 0, 0, row, 0, sources[s], 0, &box);
        }
    }
    pending_ = true;
}

bool HudlessCheck::Poll(ID3D11DeviceContext* ctx, float* differing) {
    if (!pending_) return false;
    D3D11_MAPPED_SUBRESOURCE m[2] = {};
    for (int s = 0; s < 2; ++s) {
        if (SUCCEEDED(ctx->Map(staging_[s].Get(), 0, D3D11_MAP_READ, D3D11_MAP_FLAG_DO_NOT_WAIT, &m[s]))) continue;
        if (s == 1) ctx->Unmap(staging_[0].Get(), 0);
        return false;
    }
    uint64_t different = 0;
    for (uint32_t row = 0; row < 3; ++row) {
        const uint8_t* a = static_cast<const uint8_t*>(m[0].pData) + row * m[0].RowPitch;
        const uint8_t* b = static_cast<const uint8_t*>(m[1].pData) + row * m[1].RowPitch;
        for (uint32_t x = 0; x < width_; ++x, a += 4, b += 4)
            if (std::abs(a[0] - b[0]) > 12 || std::abs(a[1] - b[1]) > 12 || std::abs(a[2] - b[2]) > 12) ++different;
    }
    ctx->Unmap(staging_[0].Get(), 0);
    ctx->Unmap(staging_[1].Get(), 0);
    pending_ = false;
    *differing = width_ ? static_cast<float>(different) / (3.0f * static_cast<float>(width_)) : 0.0f;
    return true;
}

bool HudlessCheck::Judge(float differing) {
    wrong_in_a_row_ = differing > kWrongShare ? wrong_in_a_row_ + 1 : 0;
    if (wrong_in_a_row_ >= kWrongInARow) wrong_ = true;
    return wrong_;
}

}  // namespace sfg
