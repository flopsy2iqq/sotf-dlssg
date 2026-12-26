// CaptureCoordinator (spec 6.4 "Capture slots", 6.5, 6.6, 7 step 2) on real
// D3D11/D3D12 devices, without Streamline: the per-frame first-evaluate latch
// and markers, the copy into slot N mod 3 (without a shared-fence signal), the
// refusals (null resources, deferred context, another device, unsupported
// formats), the recreate rule, CreateFeature, the subrect and MV-scale
// fallbacks, and the camera record each evaluate takes.
#include <windows.h>
#include <d3d11_4.h>
#include <d3d12.h>
#include <wrl/client.h>

#include <cstdint>
#include <cstdio>
#include <memory>
#include <string>

#include "camera_ring.h"
#include "capture_coordinator.h"
#include "capture_slots.h"
#include "fence_pair.h"
#include "gpu_test_devices.h"
#include "log.h"
#include "temp_dir.h"
#include "test_framework.h"

using Microsoft::WRL::ComPtr;
using namespace sfg;

namespace {

ComPtr<ID3D11Texture2D> Tex(ID3D11Device* device, UINT w, UINT h, DXGI_FORMAT format, UINT bind) {
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = w;
    desc.Height = h;
    desc.MipLevels = 1;
    desc.ArraySize = 1;
    desc.Format = format;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = bind;
    ComPtr<ID3D11Texture2D> tex;
    if (FAILED(device->CreateTexture2D(&desc, nullptr, &tex))) return nullptr;
    return tex;
}

// The game's DLSS inputs: R32_TYPELESS depth, R16G16_FLOAT motion vectors.
struct GameSources {
    ComPtr<ID3D11Texture2D> depth;
    ComPtr<ID3D11Texture2D> mvec;
};

GameSources MakeSources(ID3D11Device* device, UINT w, UINT h) {
    GameSources s;
    s.depth = Tex(device, w, h, DXGI_FORMAT_R32_TYPELESS, D3D11_BIND_DEPTH_STENCIL | D3D11_BIND_SHADER_RESOURCE);
    s.mvec = Tex(device, w, h, DXGI_FORMAT_R16G16_FLOAT, D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET);
    return s;
}

// Everything a coordinator needs, on one set of test devices.
struct Rig {
    sfg_test::GpuTestDevices d;
    std::unique_ptr<FencePair> fences;
    std::unique_ptr<CaptureSlots> slots;
    CameraRing camera;
    std::unique_ptr<CaptureCoordinator> coord;
    int markers = 0;  // onFirstEvaluate calls
    bool flip = true;  // set before Create

    bool Create() {
        if (!sfg_test::CreateGpuTestDevices(&d)) return false;
        std::string err;
        fences = FencePair::Create(d.device12.Get(), d.device11.Get(), &err);
        slots = CaptureSlots::Create(d.device11.Get(), d.device12.Get(), &err);
        if (!fences || !slots) {
            std::printf("  rig: %s\n", err.c_str());
            return false;
        }
        CaptureCoordinator::Deps deps;
        deps.device11 = d.device11.Get();
        deps.slots = slots.get();
        deps.fences = fences.get();
        deps.camera = &camera;
        deps.onFirstEvaluate = [this] { ++markers; };
        deps.flip = flip;
        coord = std::make_unique<CaptureCoordinator>(deps);
        return true;
    }

    // What the main thread's hook pushes for a frame with this jitter.
    void PushCamera(float jitterX, float jitterY, float fov) {
        CameraRecord c;
        c.fovVDeg = fov;
        c.jitterX = jitterX;
        c.jitterY = jitterY;
        camera.Push(c);
    }

    NgxEvaluateInputs Inputs(const GameSources& s, ID3D11DeviceContext* ctx = nullptr) const {
        NgxEvaluateInputs in;
        in.ctx = ctx ? ctx : d.ctx11.Get();
        in.depth = s.depth.Get();
        in.mvec = s.mvec.Get();
        in.jitterX = 0.25f;
        in.jitterY = -0.125f;
        D3D11_TEXTURE2D_DESC desc{};
        if (s.depth) s.depth->GetDesc(&desc);
        in.mvScaleX = -static_cast<float>(desc.Width);
        in.mvScaleY = -static_cast<float>(desc.Height);
        in.subrectW = desc.Width;
        in.subrectH = desc.Height;
        in.createFlags = 2;
        in.featureKey = 0x5000;
        in.createObserved = true;
        return in;
    }
};

bool Has(const std::string& s, const char* piece) {
    const bool ok = s.find(piece) != std::string::npos;
    if (!ok) std::printf("  '%s' does not contain '%s'\n", s.c_str(), piece);
    return ok;
}

bool Has(const std::string& s, const std::string& piece) { return Has(s, piece.c_str()); }

size_t Count(const std::string& s, const char* piece) {
    size_t n = 0;
    for (size_t pos = s.find(piece); pos != std::string::npos; pos = s.find(piece, pos + 1)) ++n;
    return n;
}

std::string Ptr(const void* p) {
    char buf[24];
    std::snprintf(buf, sizeof(buf), "%p", p);
    return buf;
}

}  // namespace

TEST(Coordinator_EveryEvaluateTakesItsCameraAndMarkersComeOnce) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);

    // Nothing pushed yet: captured, without a camera.
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK_EQ(r.markers, 1);
    FrameCapture f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 1u);
    CHECK(f.captured);
    CHECK(f.cameraMatch == CameraMatch::None);

    // HDRP hands DLSS the negated jitter. The main thread is two frames ahead.
    r.PushCamera(-0.25f, 0.125f, 61);
    r.PushCamera(-0.4f, 0.3f, 62);
    r.coord->OnEvaluate(r.Inputs(s));
    f = r.coord->EndFrame();
    CHECK(f.cameraMatch == CameraMatch::ByJitter);
    CHECK_EQ(f.camera.fovVDeg, 61.0f);
    CHECK_EQ(r.camera.Size(), 1u);

    // Two evaluates in one frame: one pair of markers, each its own record,
    // and the second one wins for the parameters.
    r.PushCamera(0.5f, 0.125f, 63);
    NgxEvaluateInputs first = r.Inputs(s);
    first.jitterX = 0.4f;
    first.jitterY = -0.3f;
    r.coord->OnEvaluate(first);
    NgxEvaluateInputs second = r.Inputs(s);
    second.jitterX = 0.5f;
    r.coord->OnEvaluate(second);
    CHECK_EQ(r.markers, 3);
    f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 2u);
    CHECK_EQ(f.camera.fovVDeg, 63.0f);
    CHECK(f.params.jitterX == 0.5f);
    CHECK_EQ(r.camera.Size(), 0u);

    // A resize empties the ring.
    r.PushCamera(-0.25f, 0.125f, 64);
    r.coord->ResetCamera();
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK(r.coord->EndFrame().cameraMatch == CameraMatch::None);
}

// HDRP renders upside down in memory: the capture is mirrored, and the
// vertical signs of the jitter and the motion vectors go with it.
TEST(Coordinator_FlippedInputsNegateTheVerticalSigns) {
    for (const bool flip : {true, false}) {
        Rig r;
        r.flip = flip;
        if (!r.Create()) return;
        GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
        REQUIRE(s.depth && s.mvec);
        r.coord->OnEvaluate(r.Inputs(s));
        const FrameCapture f = r.coord->EndFrame();
        REQUIRE(f.captured);
        CHECK_EQ(f.params.jitterX, 0.25f);
        CHECK_EQ(f.params.jitterY, flip ? 0.125f : -0.125f);
        CHECK_EQ(f.params.mvScaleX, -64.0f);
        CHECK_EQ(f.params.mvScaleY, flip ? 36.0f : -36.0f);
        CHECK_EQ(f.ngxJitterY, -0.125f);
    }
}

// A second DLSS view (a scope, a camera item) after the main one is not the
// frame DLSS-G interpolates.
TEST(Coordinator_AnotherViewDoesNotReplaceTheMainOne) {
    Rig r;
    if (!r.Create()) return;
    r.coord->SetOutputSize(128, 72);
    NgxCreateInfo main;
    main.width = 64;
    main.height = 36;
    main.outWidth = 128;
    main.outHeight = 72;
    NgxCreateInfo scope = main;
    scope.outWidth = scope.outHeight = 40;
    r.coord->OnCreateFeature(1, main);
    r.coord->OnCreateFeature(2, scope);
    r.coord->EndFrame();  // off for the frame of the create
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    GameSources t = MakeSources(r.d.device11.Get(), 20, 20);
    REQUIRE(s.depth && s.mvec && t.depth && t.mvec);
    NgxEvaluateInputs a = r.Inputs(s);
    a.featureKey = 1;
    NgxEvaluateInputs b = r.Inputs(t);
    b.featureKey = 2;
    r.coord->OnEvaluate(a);
    r.coord->OnEvaluate(b);
    FrameCapture f = r.coord->EndFrame();
    CHECK(f.captured);
    CHECK_EQ(f.params.renderW, 64u);
    CHECK_EQ(f.outWidth, 128u);
}

// The picture without the interface goes into the slot of the frame's
// capture, from the render target that is the back buffer. A camera that draws
// into a texture, even one of the same size and format, is passed over and
// keeps the picture that the frame has.
TEST(Coordinator_CapturesTheBoundBackBufferBeforeTheInterface) {
    Rig r;
    if (!r.Create()) return;
    r.coord->SetOutputSize(128, 72);
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    ComPtr<ID3D11Texture2D> back = Tex(r.d.device11.Get(), 128, 72, DXGI_FORMAT_R8G8B8A8_UNORM, D3D11_BIND_RENDER_TARGET);
    REQUIRE(s.depth && s.mvec && back);
    ComPtr<ID3D11RenderTargetView> rtv;
    REQUIRE(SUCCEEDED(r.d.device11->CreateRenderTargetView(back.Get(), nullptr, &rtv)));
    r.d.ctx11->OMSetRenderTargets(1, rtv.GetAddressOf(), nullptr);
    ID3D11DeviceContext* const ctx = r.d.ctx11.Get();
    std::string why;
    CHECK(r.coord->CaptureHudless(ctx, back.Get(), &why) == HudlessResult::NoFrame);  // no capture yet in this frame
    CHECK(!r.coord->EndFrame().hudless);
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK(r.coord->CaptureHudless(ctx, nullptr, &why) == HudlessResult::Picture);  // before the first Present
    CHECK(r.coord->CaptureHudless(ctx, back.Get(), &why) == HudlessResult::Picture);
    ComPtr<ID3D11Texture2D> mirror = Tex(r.d.device11.Get(), 128, 72, DXGI_FORMAT_R8G8B8A8_UNORM, D3D11_BIND_RENDER_TARGET);
    ComPtr<ID3D11RenderTargetView> mirrorRtv;
    REQUIRE(mirror && SUCCEEDED(r.d.device11->CreateRenderTargetView(mirror.Get(), nullptr, &mirrorRtv)));
    ctx->OMSetRenderTargets(1, mirrorRtv.GetAddressOf(), nullptr);
    CHECK(r.coord->CaptureHudless(ctx, back.Get(), &why) == HudlessResult::OtherTarget);
    CHECK(why.find("128x72 format 28") != std::string::npos);
    FrameCapture f = r.coord->EndFrame();
    CHECK(f.hudless);
    REQUIRE(r.slots->Hudless12(f.slot) != nullptr);
    CHECK_EQ(r.slots->Hudless12(f.slot)->GetDesc().Width, 128ull);
    // Only the texture's camera in a frame, then no target at all.
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK(r.coord->CaptureHudless(ctx, back.Get(), &why) == HudlessResult::OtherTarget);
    CHECK(!r.coord->EndFrame().hudless);
    ctx->OMSetRenderTargets(0, nullptr, nullptr);
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK(r.coord->CaptureHudless(ctx, back.Get(), &why) == HudlessResult::Refused);
    CHECK(!r.coord->EndFrame().hudless);
}

TEST(Coordinator_CopiesIntoSlotNmod3AndLeavesTheSharedFenceAlone) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    uint32_t slots[6] = {};
    for (int i = 0; i < 6; ++i) {
        r.coord->OnEvaluate(r.Inputs(s));
        const FrameCapture f = r.coord->EndFrame();
        REQUIRE(f.captured);
        slots[i] = f.slot;
        CHECK(r.slots->HasTextures(f.slot));
        CHECK(r.slots->Depth12(f.slot) != nullptr);
        // Tag extents come from the subrect; the MV scale and flags pass through.
        CHECK_EQ(f.params.renderW, 64u);
        CHECK_EQ(f.params.renderH, 36u);
        CHECK(f.params.mvScaleX == -64.0f);
        CHECK_EQ(f.params.createFlags, 2u);
        CHECK(!f.mvScaleMissing);
    }
    CHECK(slots[0] != slots[1] && slots[1] != slots[2] && slots[0] != slots[2]);
    CHECK_EQ(slots[3], slots[0]);
    CHECK_EQ(slots[4], slots[1]);
    CHECK_EQ(slots[5], slots[2]);
    // The capture leaves the shared fence to the Present (review finding F1).
    r.d.ctx11->Flush();
    Sleep(50);
    CHECK_EQ(r.fences->Shared12()->GetCompletedValue(), 0ull);
}

// Review finding F1. The shared fence hands the shared back buffer from one
// API to the other: at Present, D3D11 waits for the value W the D3D12 queue
// signals when it is done with the previous frame (spec 7 steps 4 and 7). A
// capture during the next frame must not satisfy that wait by itself. Here
// the D3D12 queue is held before it signals W, the game's next frame is captured,
// and D3D11's wait for W must still hold until the queue runs.
TEST(Coordinator_ACaptureDoesNotReleaseTheWaitForTheD3D12Queue) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    ComPtr<ID3D11DeviceContext4> ctx4;
    REQUIRE(SUCCEEDED(r.d.ctx11.As(&ctx4)));
    ComPtr<ID3D11Device5> device5;
    REQUIRE(SUCCEEDED(r.d.device11.As(&device5)));
    ComPtr<ID3D11Fence> marker;  // how far the D3D11 queue got
    REQUIRE(SUCCEEDED(device5->CreateFence(0, D3D11_FENCE_FLAG_NONE, IID_PPV_ARGS(&marker))));
    D3D12_COMMAND_QUEUE_DESC qd{};
    qd.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    ComPtr<ID3D12CommandQueue> queue;
    REQUIRE(SUCCEEDED(r.d.device12->CreateCommandQueue(&qd, IID_PPV_ARGS(&queue))));
    ComPtr<ID3D12Fence> hold;
    ComPtr<ID3D12Fence> idle;
    REQUIRE(SUCCEEDED(r.d.device12->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&hold))));
    REQUIRE(SUCCEEDED(r.d.device12->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&idle))));
    // Releases the queue and waits for it whatever the checks say, so that the
    // devices can be torn down.
    struct Release {
        ID3D12CommandQueue* queue;
        ID3D12Fence* hold;
        ID3D12Fence* idle;
        ~Release() {
            hold->Signal(1);
            queue->Signal(idle, 1);
            for (int i = 0; i < 500 && idle->GetCompletedValue() < 1; ++i) Sleep(1);
        }
    } release{queue.Get(), hold.Get(), idle.Get()};

    // End of frame N on the D3D12 queue: held, then W.
    const uint64_t w = r.fences->Next();
    REQUIRE(SUCCEEDED(queue->Wait(hold.Get(), 1)));
    REQUIRE(SUCCEEDED(queue->Signal(r.fences->Shared12(), w)));
    // Frame N+1 on D3D11: the game's evaluate is captured, then its Present waits for W.
    r.coord->OnEvaluate(r.Inputs(s));
    REQUIRE(SUCCEEDED(ctx4->Wait(r.fences->Shared11(), w)));
    REQUIRE(SUCCEEDED(ctx4->Signal(marker.Get(), 1)));
    r.d.ctx11->Flush();
    Sleep(200);
    const uint64_t whileHeld = marker->GetCompletedValue();
    const uint64_t sharedWhileHeld = r.fences->Shared12()->GetCompletedValue();
    std::printf("  while the D3D12 queue is held: D3D11 marker %llu, shared fence %llu (W %llu)\n",
                static_cast<unsigned long long>(whileHeld), static_cast<unsigned long long>(sharedWhileHeld),
                static_cast<unsigned long long>(w));
    CHECK(r.coord->EndFrame().captured);
    CHECK_EQ(whileHeld, 0ull);  // D3D11 still waits for the D3D12 queue
    CHECK(sharedWhileHeld < w);

    REQUIRE(SUCCEEDED(hold->Signal(1)));
    for (int i = 0; i < 5000 && marker->GetCompletedValue() < 1; ++i) Sleep(1);
    CHECK_EQ(marker->GetCompletedValue(), 1ull);
    CHECK(r.fences->Shared12()->GetCompletedValue() >= w);
}

TEST(Coordinator_NullResourcesGiveNoCaptureAndKeepTheSlot) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    for (int i = 0; i < 3; ++i) {  // fill all three slots
        r.coord->OnEvaluate(r.Inputs(s));
        REQUIRE(r.coord->EndFrame().captured);
    }
    NgxEvaluateInputs in = r.Inputs(s);
    in.depth = nullptr;
    r.coord->OnEvaluate(in);
    FrameCapture f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 1u);  // the game's evaluate: it counts and emits markers
    CHECK(!f.captured);
    CHECK(Has(f.reason, "no depth"));
    CHECK(r.slots->HasTextures(f.slot));  // not destroyed
    in = r.Inputs(s);
    in.mvec = nullptr;
    r.coord->OnEvaluate(in);
    f = r.coord->EndFrame();
    CHECK(!f.captured);
    CHECK(Has(f.reason, "no motion vectors"));
    CHECK(r.slots->HasTextures(f.slot));
    CHECK_EQ(r.markers, 5);
}

// Review finding F5: "the last evaluate wins" only for an evaluate that
// reaches the slot. A later counted evaluate of the same frame that is
// refused first (null depth or motion vectors, a slot still in use) keeps
// the frame's earlier capture and its parameters.
TEST(Coordinator_ARefusedLaterEvaluateKeepsTheFramesCapture) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    GameSources other = MakeSources(r.d.device11.Get(), 96, 54);
    REQUIRE(s.depth && s.mvec && other.depth && other.mvec);

    NgxEvaluateInputs noDepth = r.Inputs(s);
    noDepth.depth = nullptr;
    noDepth.jitterX = 0.5f;
    NgxEvaluateInputs noMvec = r.Inputs(s);
    noMvec.mvec = nullptr;
    for (int i = 0; i < 3; ++i) {  // every slot exists: the frames below are not forced off
        r.coord->OnEvaluate(r.Inputs(s));
        REQUIRE(r.coord->EndFrame().captured);
    }
    for (const NgxEvaluateInputs& refused : {noDepth, noMvec}) {
        r.coord->OnEvaluate(r.Inputs(s));
        r.coord->OnEvaluate(refused);
        const FrameCapture f = r.coord->EndFrame();
        CHECK_EQ(f.evaluates, 2u);
        CHECK(f.captured);
        CHECK(!f.forcedOff);
        CHECK(f.params.jitterX == 0.25f);  // the captured evaluate's
        CHECK_EQ(f.params.renderW, 64u);
    }

    // A later evaluate whose sources need a slot the GPU may still read.
    for (int i = 0; i < 3; ++i) {
        r.coord->OnEvaluate(r.Inputs(s));
        const FrameCapture f = r.coord->EndFrame();
        REQUIRE(f.captured);
        r.coord->NoteTagged(f.slot, 1000);  // progress never gets there
    }
    r.coord->OnEvaluate(r.Inputs(s));
    r.coord->OnEvaluate(r.Inputs(other));
    const FrameCapture f = r.coord->EndFrame();
    CHECK(f.captured);
    CHECK_EQ(f.params.renderW, 64u);
    CHECK(r.slots->Matches(f.slot, s.depth.Get(), s.mvec.Get()));
}

TEST(Coordinator_DeferredContextAndOtherDeviceAreNotTheGames) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    ComPtr<ID3D11DeviceContext> deferred;
    REQUIRE(SUCCEEDED(r.d.device11->CreateDeferredContext(0, &deferred)));
    r.coord->OnEvaluate(r.Inputs(s, deferred.Get()));
    FrameCapture f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 0u);
    CHECK(!f.captured);
    CHECK(Has(f.reason, "deferred context"));
    CHECK_EQ(r.markers, 0);

    sfg_test::GpuTestDevices other;
    REQUIRE(sfg_test::CreateGpuTestDevices(&other));
    GameSources os = MakeSources(other.device11.Get(), 64, 36);
    r.coord->OnEvaluate(r.Inputs(os, other.ctx11.Get()));
    f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 0u);
    CHECK(!f.captured);
    CHECK(Has(f.reason, "not the game's D3D11 device"));
    CHECK_EQ(r.markers, 0);
}

// Diagnostics (GitHub issue 10): every evaluate the coordinator is handed
// counts as seen, also one it ignores for its context or its device, so that
// the stats line can count the Presents that had no DLSS evaluate at all.
TEST(Coordinator_EveryEvaluateCountsAsSeenAlsoAnIgnoredOne) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    FrameCapture f = r.coord->EndFrame();
    CHECK_EQ(f.allEvaluates, 0u);
    r.coord->OnEvaluate(r.Inputs(s));
    r.coord->OnEvaluate(r.Inputs(s));
    f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 2u);
    CHECK_EQ(f.allEvaluates, 2u);

    ComPtr<ID3D11DeviceContext> deferred;
    REQUIRE(SUCCEEDED(r.d.device11->CreateDeferredContext(0, &deferred)));
    r.coord->OnEvaluate(r.Inputs(s, deferred.Get()));
    sfg_test::GpuTestDevices other;
    REQUIRE(sfg_test::CreateGpuTestDevices(&other));
    GameSources os = MakeSources(other.device11.Get(), 64, 36);
    r.coord->OnEvaluate(r.Inputs(os, other.ctx11.Get()));
    f = r.coord->EndFrame();
    CHECK_EQ(f.evaluates, 0u);
    CHECK_EQ(f.allEvaluates, 2u);
    CHECK_EQ(r.coord->EndFrame().allEvaluates, 0u);
}

// Diagnostics (GitHub issue 10): the first evaluate whose device is not the
// game's logs, once, what the two devices are, whose immediate context the
// evaluate's context is, and which device owns its depth and motion vectors.
TEST(Coordinator_FirstEvaluateOnAnotherDeviceDescribesBothDevicesOnce) {
    Rig r;
    if (!r.Create()) return;
    sfg_test::GpuTestDevices other;
    REQUIRE(sfg_test::CreateGpuTestDevices(&other));
    GameSources os = MakeSources(other.device11.Get(), 64, 36);
    REQUIRE(os.depth && os.mvec);
    sfg_test::TempDir dir(L"coordinator_mismatch");
    const std::wstring logPath = dir.Str() + L"\\bridge.log";
    REQUIRE(LogOpen(logPath, LogLevel::Info));
    for (int i = 0; i < 2; ++i) {
        r.coord->OnEvaluate(r.Inputs(os, other.ctx11.Get()));
        CHECK(!r.coord->EndFrame().captured);
    }
    LogClose();
    const std::string log = sfg_test::ReadAll(logPath);
    CHECK_EQ(Count(log, " INFO diag: first DLSS evaluate on another device: ctx "), static_cast<size_t>(1));
    CHECK(Has(log, "ctx " + Ptr(other.ctx11.Get()) + " (immediate, vtable "));
    CHECK(Has(log, "the evaluate's device: " + Ptr(other.device11.Get()) + " (identity "));
    CHECK(Has(log, "the game's device: " + Ptr(r.d.device11.Get()) + " (identity "));
    CHECK(Has(log, "; its immediate context " + Ptr(other.ctx11.Get()) + " (this ctx); ReShade unwrap 0x"));
    CHECK(Has(log, "; its immediate context " + Ptr(r.d.ctx11.Get()) + " (not this ctx); ReShade unwrap 0x"));
    CHECK(Has(log, "depth " + Ptr(os.depth.Get()) + " (device " + Ptr(other.device11.Get()) +
                       "): the game's device no, the evaluate's device yes"));
    CHECK(Has(log, "motion vectors " + Ptr(os.mvec.Get()) + " (device " + Ptr(other.device11.Get()) +
                       "): the game's device no, the evaluate's device yes"));
    // Whether it is a pass-through chain's device; the factory hook tests'
    // released devices may share its address, so only the line is checked.
    CHECK(Has(log, "diag:   the evaluate's device is "));
    if (log.find(" diag: first DLSS evaluate") == std::string::npos) std::printf("  log:\n%s\n", log.c_str());
}

TEST(Coordinator_UnsupportedSourceFormatGivesNoCapture) {
    Rig r;
    if (!r.Create()) return;
    GameSources s;
    s.depth = Tex(r.d.device11.Get(), 64, 36, DXGI_FORMAT_R8G8B8A8_UNORM, D3D11_BIND_SHADER_RESOURCE);
    s.mvec = Tex(r.d.device11.Get(), 64, 36, DXGI_FORMAT_R16G16_FLOAT, D3D11_BIND_SHADER_RESOURCE);
    REQUIRE(s.depth && s.mvec);
    r.coord->OnEvaluate(r.Inputs(s));
    const FrameCapture f = r.coord->EndFrame();
    CHECK(!f.captured);
    CHECK(Has(f.reason, "no capture"));
    CHECK(!r.slots->HasTextures(f.slot));
}

TEST(Coordinator_ChangedSourcesWaitForTheGpuBeforeRecreating) {
    Rig r;
    if (!r.Create()) return;
    GameSources before = MakeSources(r.d.device11.Get(), 64, 36);
    GameSources after = MakeSources(r.d.device11.Get(), 96, 54);
    REQUIRE(before.depth && after.depth);
    uint32_t slot0 = 0;
    for (int i = 0; i < 3; ++i) {
        r.coord->OnEvaluate(r.Inputs(before));
        const FrameCapture f = r.coord->EndFrame();
        REQUIRE(f.captured);
        if (i == 0) slot0 = f.slot;
        // The D3D12 side "tagged" it with a value progress has not reached.
        r.coord->NoteTagged(f.slot, 1000 + static_cast<uint64_t>(i));
    }
    // Slot 0's turn with new sources: the GPU may still read it.
    r.coord->OnEvaluate(r.Inputs(after));
    FrameCapture f = r.coord->EndFrame();
    CHECK_EQ(f.slot, slot0);
    CHECK(!f.captured);
    CHECK(Has(f.reason, "still in use"));
    CHECK(r.slots->Matches(slot0, before.depth.Get(), before.mvec.Get()));  // untouched
    // Progress passes the tag value: the slot is recreated at its next turn,
    // and that frame has DLSS-G off.
    REQUIRE(SUCCEEDED(r.fences->Progress()->Signal(1002)));
    for (int i = 0; i < 2; ++i) {
        r.coord->OnEvaluate(r.Inputs(after));
        f = r.coord->EndFrame();
        CHECK(f.captured);
        CHECK(f.forcedOff);
        CHECK(Has(f.reason, "recreated"));
    }
    r.coord->OnEvaluate(r.Inputs(after));
    f = r.coord->EndFrame();
    CHECK_EQ(f.slot, slot0);
    CHECK(f.captured);
    CHECK(f.forcedOff);
    CHECK(r.slots->Matches(slot0, after.depth.Get(), after.mvec.Get()));
    // Steady again.
    r.coord->OnEvaluate(r.Inputs(after));
    f = r.coord->EndFrame();
    CHECK(f.captured);
    CHECK(!f.forcedOff);
}

TEST(Coordinator_CreateFeatureTurnsTheFrameOffAndRecreatesEverySlot) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    for (int i = 0; i < 3; ++i) {
        r.coord->OnEvaluate(r.Inputs(s));
        REQUIRE(r.coord->EndFrame().captured);
    }
    NgxCreateInfo info;
    info.featureId = 1;
    info.width = 64;
    info.height = 36;
    info.outWidth = 128;
    info.outHeight = 72;
    info.createFlags = 2;
    r.coord->OnCreateFeature(0x5000, info);
    // Every slot is recreated at its turn (progress is 0 and nothing was
    // tagged, so without a wait), and each of those frames is off.
    for (int i = 0; i < 3; ++i) {
        r.coord->OnEvaluate(r.Inputs(s));
        const FrameCapture f = r.coord->EndFrame();
        CHECK(f.captured);
        CHECK(f.forcedOff);
        if (i == 0) CHECK(Has(f.reason, "DLSS feature re-created"));
        CHECK_EQ(f.outWidth, 128u);
        CHECK_EQ(f.outHeight, 72u);
    }
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK(!r.coord->EndFrame().forcedOff);
}

TEST(Coordinator_SubrectZeroFallsBackAndMvScaleZeroIsFlagged) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    // Without a create record: the depth texture's size.
    NgxEvaluateInputs in = r.Inputs(s);
    in.subrectW = 0;
    in.subrectH = 0;
    in.featureKey = 0x7000;
    in.createObserved = false;
    r.coord->OnEvaluate(in);
    FrameCapture f = r.coord->EndFrame();
    CHECK(f.captured);
    CHECK_EQ(f.params.renderW, 64u);
    CHECK_EQ(f.params.renderH, 36u);
    // With a create record: its render size.
    NgxCreateInfo info;
    info.featureId = 1;
    info.width = 60;
    info.height = 30;
    r.coord->OnCreateFeature(0x7000, info);
    r.coord->OnEvaluate(in);
    f = r.coord->EndFrame();
    CHECK_EQ(f.params.renderW, 60u);
    CHECK_EQ(f.params.renderH, 30u);
    // A missing MV scale is flagged, the capture itself still happens.
    in = r.Inputs(s);
    in.mvScaleX = 0.0f;
    r.coord->OnEvaluate(in);
    f = r.coord->EndFrame();
    CHECK(f.captured);
    CHECK(f.mvScaleMissing);
}

TEST(Coordinator_ResetIsOredAcrossTheFramesEvaluates) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    NgxEvaluateInputs in = r.Inputs(s);
    in.reset = true;
    r.coord->OnEvaluate(in);
    in.reset = false;
    r.coord->OnEvaluate(in);
    CHECK(r.coord->EndFrame().params.ngxReset);
    r.coord->OnEvaluate(in);
    CHECK(!r.coord->EndFrame().params.ngxReset);
}

// Review finding F4 (and phase-1 item S5): when the game stops calling DLSS, the
// source-view cache must not keep the game's depth texture alive for the rest of
// the session. After 60 frames without a counted evaluate it is released,
// and the next evaluate captures as before.
TEST(Coordinator_ReleasesTheGamesDepthTextureWhenDlssStops) {
    Rig r;
    if (!r.Create()) return;
    GameSources s = MakeSources(r.d.device11.Get(), 64, 36);
    REQUIRE(s.depth && s.mvec);
    const auto refs = [](IUnknown* p) {
        p->AddRef();
        return p->Release();
    };
    const ULONG alone = refs(s.depth.Get());
    r.coord->OnEvaluate(r.Inputs(s));
    REQUIRE(r.coord->EndFrame().captured);
    CHECK_EQ(r.slots->CachedSourceViews(), 2u);
    CHECK(refs(s.depth.Get()) > alone);
    for (int i = 0; i < 59; ++i) CHECK(!r.coord->EndFrame().captured);
    CHECK_EQ(r.slots->CachedSourceViews(), 2u);  // a short gap keeps the view
    CHECK(!r.coord->EndFrame().captured);          // the 60th frame without an evaluate
    CHECK_EQ(r.slots->CachedSourceViews(), 0u);
    CHECK_EQ(refs(s.depth.Get()), alone);
    r.coord->OnEvaluate(r.Inputs(s));
    CHECK(r.coord->EndFrame().captured);
    CHECK_EQ(r.slots->CachedSourceViews(), 2u);
}

