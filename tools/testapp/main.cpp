// The test app: what sotf-dlssg meets in Sons Of The Forest, without the game.
//
// A window of class UnityWndClass, Unity's flip swap chain, a main thread that
// pumps messages and runs the C# side (the fake GameAssembly.dll), and a
// render thread that evaluates DLSS (fake_nvngx.dll), runs the pipeline's last
// pass on two cameras, draws the interface and presents. The bridge is <exe dir>\dxgi.dll; the
// loader binds this exe's dxgi.dll import to it, as UnityPlayer.dll's.
//
// The bridge's log (<exe dir>\sotf-dlssg\logs\bridge.log) holds the evidence.
// The checks are in tools\run-testapp.ps1, which also writes sotf-dlssg.ini;
// this program only prints what it did. Exit codes: 0 all calls succeeded,
// 1 one failed, 2 set-up error.
#include <windows.h>
#include <d3d11_1.h>
#include <dxgi1_6.h>
#include <wrl/client.h>

#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

#include "fake_gameassembly/fake_gameassembly.h"
#include "fake_nvngx/fake_nvngx.h"
#include "ngx_hook.h"
#include "ngx_params.h"

using Microsoft::WRL::ComPtr;

namespace {

struct Options {
    int frames = 600;
    int fps = 0;             // 0: as fast as the chain takes them
    UINT width = 1280, height = 720;
    bool visible = false;
    bool focus = false;      // visible, and in front: DLSS-G generates nothing for a window without the focus
    bool resize = false;     // the window grows at a third of the run
    bool blt = false;        // exclusive fullscreen's kind of chain
    bool noCamera = false;   // the C# side never runs the DLSS pass
    bool menu = false;       // the cursor shows for the middle third
    bool page = false;       // the graphics page is open; the row picks 3X, then Off
};

bool g_ok = true;
bool Check(HRESULT hr, const char* what) {
    if (SUCCEEDED(hr)) return true;
    std::printf("testapp: %s failed: 0x%08lX\n", what, static_cast<unsigned long>(hr));
    g_ok = false;
    return false;
}

LRESULT CALLBACK WndProc(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcW(h, m, w, l); }

void Pump() {
    MSG msg;
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

float Halton(uint32_t i, uint32_t base) {
    float f = 1, r = 0;
    for (; i; i /= base) {
        f /= static_cast<float>(base);
        r += f * static_cast<float>(i % base);
    }
    return r;
}

// HDRP's camera of a frame: it walks along x and turns slowly.
FakeGaCamera CameraAt(int frame, UINT w, UINT h) {
    FakeGaCamera c{};
    const float yaw = 0.002f * static_cast<float>(frame);
    const float cs = std::cos(yaw), sn = std::sin(yaw);
    const float axes[3][3] = {{cs, 0, -sn}, {0, 1, 0}, {-sn, 0, -cs}};  // right, up, back
    for (int row = 0; row < 3; ++row)
        for (int col = 0; col < 3; ++col) c.view[row + 4 * col] = axes[row][col];
    c.view[15] = 1;
    const float t = 1.0f / std::tan(35.0f / 57.29578f), n = 0.1f, f = 5000;
    c.proj[0] = t * static_cast<float>(h) / static_cast<float>(w);
    c.proj[5] = -t;
    c.proj[11] = -1;
    c.pos[0] = 0.02f * static_cast<float>(frame);
    c.pos[1] = 1.7f;
    c.jitter[0] = Halton(static_cast<uint32_t>(frame % 64 + 1), 2) - 0.5f;
    c.jitter[1] = Halton(static_cast<uint32_t>(frame % 64 + 1), 3) - 0.5f;
    c.zBuffer[0] = f / n - 1;
    c.zBuffer[1] = 1;
    c.zBuffer[2] = 1 / n - 1 / f;
    c.zBuffer[3] = 1 / f;
    c.width = static_cast<int>(w);
    c.height = static_cast<int>(h);
    c.firstFrame = frame == 0;
    return c;
}

// The render thread's side.
struct Renderer {
    ComPtr<ID3D11Device> dev;
    ComPtr<ID3D11DeviceContext> ctx;
    ComPtr<ID3D11DeviceContext1> ctx1;
    ComPtr<IDXGISwapChain1> chain;
    ComPtr<ID3D11RenderTargetView> rtv;
    ComPtr<ID3D11RenderTargetView> mirrorRtv;  // a second camera's texture, of the back buffer's size
    ComPtr<ID3D11Texture2D> depth, mvec;
    ComPtr<ID3D11DepthStencilView> dsv;
    ComPtr<ID3D11RenderTargetView> mvecRtv;
    sfg::NgxParameter* params = nullptr;
    sfg::PfnNgxCreateFeature create = nullptr;
    sfg::PfnNgxEvaluateFeature eval = nullptr;
    sfg::NgxHandle* feature = nullptr;
    FakeGa* ga = nullptr;
    UINT outW = 0, outH = 0, w = 0, h = 0;

    // Render targets larger than the picture, as HDRP keeps them after a
    // change of the DLSS mode; the picture lies in the first rows.
    bool Size(UINT outWidth, UINT outHeight) {
        outW = outWidth;
        outH = outHeight;
        w = outW * 2 / 3;
        h = outH * 2 / 3;
        ComPtr<ID3D11Texture2D> back;
        rtv.Reset();
        if (!Check(chain->GetBuffer(0, IID_PPV_ARGS(&back)), "GetBuffer")) return false;
        if (!Check(dev->CreateRenderTargetView(back.Get(), nullptr, &rtv), "the back buffer's view")) return false;
        D3D11_TEXTURE2D_DESC td{};
        back->GetDesc(&td);
        td.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        td.MiscFlags = 0;
        ComPtr<ID3D11Texture2D> mirror;
        if (!Check(dev->CreateTexture2D(&td, nullptr, &mirror), "the second camera's texture")) return false;
        if (!Check(dev->CreateRenderTargetView(mirror.Get(), nullptr, mirrorRtv.ReleaseAndGetAddressOf()), "its view"))
            return false;
        td = {};
        td.Width = w + 64;
        td.Height = h + 32;
        td.MipLevels = td.ArraySize = td.SampleDesc.Count = 1;
        td.Format = DXGI_FORMAT_R32G8X24_TYPELESS;
        td.BindFlags = D3D11_BIND_DEPTH_STENCIL | D3D11_BIND_SHADER_RESOURCE;
        if (!Check(dev->CreateTexture2D(&td, nullptr, depth.ReleaseAndGetAddressOf()), "the depth texture")) return false;
        const CD3D11_DEPTH_STENCIL_VIEW_DESC dd(D3D11_DSV_DIMENSION_TEXTURE2D, DXGI_FORMAT_D32_FLOAT_S8X24_UINT);
        if (!Check(dev->CreateDepthStencilView(depth.Get(), &dd, dsv.ReleaseAndGetAddressOf()), "the depth view"))
            return false;
        td.Format = DXGI_FORMAT_R16G16_FLOAT;
        td.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        if (!Check(dev->CreateTexture2D(&td, nullptr, mvec.ReleaseAndGetAddressOf()), "the motion texture")) return false;
        if (!Check(dev->CreateRenderTargetView(mvec.Get(), nullptr, mvecRtv.ReleaseAndGetAddressOf()), "its view"))
            return false;
        params->Set(sfg::ngxkey::kWidth, w);
        params->Set(sfg::ngxkey::kHeight, h);
        params->Set(sfg::ngxkey::kOutWidth, outW);
        params->Set(sfg::ngxkey::kOutHeight, outH);
        // Low-resolution motion vectors, inverted depth, sharpening off.
        params->Set(sfg::ngxkey::kCreateFlags, 2 | 8);
        return create(ctx.Get(), sfg::kNgxFeatureSuperSampling, params, &feature) == sfg::kNgxSuccess;
    }

    struct Binding {
        ID3D11DeviceContext* ctx;
        ID3D11RenderTargetView* target;
        static void Bind(void* user) {
            const Binding* b = static_cast<const Binding*>(user);
            b->ctx->OMSetRenderTargets(1, &b->target, nullptr);
        }
    };

    void Frame(int frame, const FakeGaCamera& cam, UINT interval) {
        const float depthFar = 0.0005f + 0.0001f * static_cast<float>(frame % 8);
        ctx->ClearDepthStencilView(dsv.Get(), D3D11_CLEAR_DEPTH, depthFar, 0);
        const float still[4] = {0.0008f, 0, 0, 0};
        ctx->ClearRenderTargetView(mvecRtv.Get(), still);
        params->Set(sfg::ngxkey::kDepth, static_cast<ID3D11Resource*>(depth.Get()));
        params->Set(sfg::ngxkey::kMotionVectors, static_cast<ID3D11Resource*>(mvec.Get()));
        params->Set(sfg::ngxkey::kJitterOffsetX, -cam.jitter[0]);
        params->Set(sfg::ngxkey::kJitterOffsetY, -cam.jitter[1]);
        params->Set(sfg::ngxkey::kMvScaleX, -static_cast<float>(w));
        params->Set(sfg::ngxkey::kMvScaleY, -static_cast<float>(h));
        params->Set(sfg::ngxkey::kSubrectWidth, w);
        params->Set(sfg::ngxkey::kSubrectHeight, h);
        params->Set(sfg::ngxkey::kReset, frame == 0 ? 1 : 0);
        if (eval(ctx.Get(), feature, params, nullptr) != sfg::kNgxSuccess) g_ok = false;

        // The picture: a background with a moving block.
        const float sky[4] = {0.25f, 0.4f, 0.55f, 1}, block[4] = {0.8f, 0.5f, 0.1f, 1}, ui[4] = {1, 1, 1, 1};
        const LONG x = static_cast<LONG>(static_cast<UINT>(frame * 4) % outW);
        const D3D11_RECT r{x, static_cast<LONG>(outH / 3), x + static_cast<LONG>(outW / 8), static_cast<LONG>(outH / 2)};
        ID3D11RenderTargetView* target = rtv.Get();
        ctx1->ClearView(target, sky, nullptr, 0);
        ctx1->ClearView(target, block, &r, 1);
        // The pipeline's last pass of the main camera and of one that draws
        // into a texture, in turns before and behind it; then the interface.
        Binding screen{ctx.Get(), target}, mirror{ctx.Get(), mirrorRtv.Get()};
        if (frame % 2) ga->RunFinalTargetPass(Binding::Bind, &mirror);
        ga->RunFinalTargetPass(Binding::Bind, &screen);
        if (frame % 2 == 0) ga->RunFinalTargetPass(Binding::Bind, &mirror);
        const LONG mid = static_cast<LONG>(outH / 2);
        const D3D11_RECT hud{20, mid - 20, 220, mid + 20};
        ctx1->ClearView(target, ui, &hud, 1);
        Check(chain->Present(interval, 0), "Present");
        ctx->OMSetRenderTargets(0, nullptr, nullptr);
    }
};

// One frame at a time on the render thread, as Unity's gfx device worker: the
// main thread hands a frame over and pumps messages meanwhile.
class Worker {
public:
    Worker() : thread_([this] { Loop(); }) {}
    ~Worker() {
        Post([this] { stop_ = true; });
        thread_.join();
    }
    template <class F>
    void Run(F&& f) {
        Post(std::forward<F>(f));
        std::unique_lock<std::mutex> lock(m_);
        // The main thread waits without pumping, as Unity does.
        cv_.wait(lock, [this] { return !job_; });
    }

private:
    template <class F>
    void Post(F&& f) {
        std::lock_guard<std::mutex> lock(m_);
        job_ = std::forward<F>(f);
        cv_.notify_all();
    }
    void Loop() {
        std::unique_lock<std::mutex> lock(m_);
        while (!stop_) {
            cv_.wait(lock, [this] { return static_cast<bool>(job_); });
            const auto job = job_;
            lock.unlock();
            job();
            lock.lock();
            job_ = nullptr;
            cv_.notify_all();
        }
    }
    std::mutex m_;
    std::condition_variable cv_;
    std::function<void()> job_;
    bool stop_ = false;
    std::thread thread_;
};

template <class T>
T Proc(HMODULE m, const char* name) {
    return reinterpret_cast<T>(GetProcAddress(m, name));
}

}  // namespace

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IONBF, 0);
    Options o;
    for (int i = 1; i < argc; ++i) {
        const std::string a = argv[i];
        const auto number = [&] { return i + 1 < argc ? std::atoi(argv[++i]) : 0; };
        if (a == "--frames") o.frames = number();
        else if (a == "--fps") o.fps = number();
        else if (a == "--width") o.width = static_cast<UINT>(number());
        else if (a == "--height") o.height = static_cast<UINT>(number());
        else if (a == "--visible") o.visible = true;
        else if (a == "--focus") o.focus = true;
        else if (a == "--resize") o.resize = true;
        else if (a == "--blt") o.blt = true;
        else if (a == "--no-camera") o.noCamera = true;
        else if (a == "--menu") o.menu = true;
        else if (a == "--page") o.page = true;
        else {
            std::printf("testapp: unknown option %s\n", a.c_str());
            return 2;
        }
    }

    WNDCLASSW wc{};
    wc.lpfnWndProc = WndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"UnityWndClass";
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&wc);
    const HWND hwnd = CreateWindowExW(0, wc.lpszClassName, L"sotf-dlssg test app", WS_POPUP, 0, 0,
                                      static_cast<int>(o.width), static_cast<int>(o.height), nullptr, nullptr,
                                      wc.hInstance, nullptr);
    if (!hwnd) return 2;
    if (o.visible) ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    if (o.focus) {
        ShowWindow(hwnd, SW_SHOW);
        SetForegroundWindow(hwnd);
    }

    Renderer r;
    ComPtr<IDXGIFactory2> factory;
    if (!Check(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "CreateDXGIFactory1")) return 2;
    ComPtr<IDXGIAdapter1> adapter;
    if (!Check(factory->EnumAdapters1(0, &adapter), "EnumAdapters1")) return 2;
    if (!Check(D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION,
                                 &r.dev, nullptr, &r.ctx),
               "D3D11CreateDevice"))
        return 2;
    r.ctx.As(&r.ctx1);

    // The chain Unity makes: windowed flip, or the blt one of exclusive fullscreen.
    DXGI_SWAP_CHAIN_DESC1 desc{};
    desc.Width = o.width;
    desc.Height = o.height;
    desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT | DXGI_USAGE_SHADER_INPUT;
    desc.BufferCount = o.blt ? 1 : 2;
    desc.SwapEffect = o.blt ? DXGI_SWAP_EFFECT_DISCARD : DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
    desc.Flags = DXGI_SWAP_CHAIN_FLAG_ALLOW_MODE_SWITCH;
    if (!o.blt) desc.Flags |= DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT | DXGI_SWAP_CHAIN_FLAG_ALLOW_TEARING;
    if (!Check(factory->CreateSwapChainForHwnd(r.dev.Get(), hwnd, &desc, nullptr, nullptr, &r.chain),
               "CreateSwapChainForHwnd"))
        return 2;
    HANDLE waitable = nullptr;
    ComPtr<IDXGISwapChain2> chain2;
    if (!o.blt && SUCCEEDED(r.chain.As(&chain2))) waitable = chain2->GetFrameLatencyWaitableObject();

    // The C# side appears after the swap chain, as in the game.
    const HMODULE gaModule = LoadLibraryW(L"GameAssembly.dll");
    const auto getGa = gaModule ? Proc<FakeGaGetFn>(gaModule, "FakeGaGet") : nullptr;
    const HMODULE ngx = LoadLibraryW(L"fake_nvngx.dll");
    if (!getGa || !ngx) return 2;
    FakeGa* const ga = r.ga = getGa();
    r.create = Proc<sfg::PfnNgxCreateFeature>(ngx, "NVSDK_NGX_D3D11_CreateFeature");
    r.eval = Proc<sfg::PfnNgxEvaluateFeature>(ngx, "NVSDK_NGX_D3D11_EvaluateFeature");
    Proc<FakeNgxState* (*)()>(ngx, "FakeNgxGetState")()->nextHandle = &r;
    Proc<int (*)(sfg::NgxParameter**)>(ngx, "NVSDK_NGX_D3D11_AllocateParameters")(&r.params);
    if (!r.create || !r.eval || !r.params) return 2;

    {
        Worker worker;
        worker.Run([&] { g_ok = r.Size(o.width, o.height) && g_ok; });
        // Unity's loading screen: the bridge installs its hooks from the
        // message loop meanwhile.
        const ULONGLONG begin = GetTickCount64();
        while (GetTickCount64() - begin < 1500) {
            Pump();
            Sleep(10);
        }
        if (o.page) ga->OpenPage();
        FakeGaCamera cam = CameraAt(0, r.w, r.h);
        void* const camera = ga->NewCamera(&cam);
        const ULONGLONG start = GetTickCount64();
        for (int i = 0; i < o.frames; ++i) {
            Pump();
            if (waitable) WaitForSingleObjectEx(waitable, 1000, TRUE);
            if (o.resize && i == o.frames / 3) {
                worker.Run([&] {
                    r.rtv.Reset();
                    r.ctx->ClearState();
                    r.ctx->Flush();
                    Check(r.chain->ResizeBuffers(0, o.width + 160, o.height + 90, DXGI_FORMAT_UNKNOWN, desc.Flags),
                          "ResizeBuffers");
                    g_ok = r.Size(o.width + 160, o.height + 90) && g_ok;
                });
            }
            const bool cursor = o.menu && i >= o.frames / 3 && i < 2 * o.frames / 3;
            if (cursor != ga->cursorVisible || i == 0) ShowCursor(cursor);
            ga->cursorVisible = cursor;
            if (o.page) {
                if (i == o.frames / 3 && ga->RowCount() == 4) ga->Choose(2, 2);  // 3X
                if (i == 2 * o.frames / 3 && ga->RowCount() == 4) ga->Choose(2, 0);  // Off
                ga->UpdatePage();
            }
            cam = CameraAt(i, r.w, r.h);
            ga->SetCamera(camera, &cam);
            if (!o.noCamera) ga->RunDlssPass(camera);
            worker.Run([&] { r.Frame(i, cam, 0); });
            if (o.fps) {
                const ULONGLONG due = start + static_cast<ULONGLONG>(i + 1) * 1000 / static_cast<ULONGLONG>(o.fps);
                while (GetTickCount64() < due) Sleep(1);
            }
        }
        const ULONGLONG ms = GetTickCount64() - start;
        if (o.focus) std::printf("testapp: the window %s the focus\n", GetForegroundWindow() == hwnd ? "has" : "does not have");
        std::printf("testapp: %d frames in %llu ms\n", o.frames, ms);
        if (o.page) {
            std::printf("testapp: rows %d, label \"%s\", options %s, value %d, game setting writes %d\n", ga->RowCount(),
                        ga->RowCount() == 4 ? ga->RowLabel(2) : "", ga->RowCount() == 4 ? ga->RowOptions(2) : "",
                        ga->RowCount() == 4 ? ga->RowValue(2) : -1, ga->gameSettingWrites);
            ga->ClosePage();
        }
        worker.Run([&] {
            r.rtv.Reset();
            r.ctx->ClearState();
            r.ctx->Flush();
        });
    }
    chain2.Reset();
    const ULONGLONG release = GetTickCount64();
    r.chain.Reset();
    std::printf("testapp: the swap chain's release took %llu ms\n", GetTickCount64() - release);
    if (waitable) CloseHandle(waitable);
    r.ctx->Flush();
    DestroyWindow(hwnd);
    std::printf("testapp: %s\n", g_ok ? "every call succeeded" : "a call failed");
    return g_ok ? 0 : 1;
}
