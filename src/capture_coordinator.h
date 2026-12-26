#pragma once
// CaptureCoordinator: the NGX evaluate sink the presenter owns. It turns the
// game's counted DLSS evaluates into one capture per frame:
//
// Render thread (OnEvaluate, after NGX's original returned, on the immediate
// context):
//  - an evaluate on a deferred context, or on a context whose device is not
//    the game's D3D11 device (native identities compared, so a ReShade proxy
//    counts as the device it wraps), is ignored: no capture, no markers;
//  - the first qualifying evaluate of the frame calls onFirstEvaluate (the
//    presenter emits PCL SimulationEnd and RenderSubmitStart);
//  - every qualifying evaluate takes its own camera record from the ring by
//    its jitter (CameraRing::Take), whether or not it is captured, so that a
//    second DLSS camera cannot leave a stale record behind;
//  - an evaluate whose output size is not the swap chain's, after one whose
//    was, is another view (a scope, a map): it does not replace the capture;
//  - null depth or motion vectors: no capture this frame (the slot is kept);
//  - slot = frame index mod 3, and DecideSlot (fg_policy.h) with the progress
//    fence and the value that last tagged the slot: Copy, Recreate (the frame
//    is then forced off), or Skip (no capture until the GPU is done);
//    CaptureSlots refusing the sources (format, MSAA, ...) is no capture;
//  - CaptureSlots::Copy on the given context, mirrored top to bottom unless
//    deps.flip is off (CaptureRegion). The y of the jitter and of the MV
//    scale change sign with it. No fence is signalled: the Present's own
//    shared-fence signal follows the copy on the same immediate context, and
//    the D3D12 queue waits for it before it reads the slot. A capture signal
//    would release the game's wait for the D3D12 queue at the next Present;
//  - the last evaluate of the frame that reaches the slot wins for the
//    resources, parameters and camera; one refused before that keeps the
//    frame's earlier capture; Reset is OR-ed over the frame's evaluates;
//  - subrect 0 falls back to the feature's create Width/Height, else the
//    depth texture's size; an MV scale of 0 is flagged (DLSS-G off).
// OnCreateFeature records the create parameters per feature, forces every
// slot to be recreated at its next turn (after progress passed its last tag)
// and forces the current frame off.
//
// Present thread: EndFrame hands the frame's capture to the Present that ends
// it and starts the next frame. After 60 frames in a row without an evaluate,
// the capture slots release their references to the game's textures
// (DropSourceViews). NoteTagged records the progress value after which the
// D3D12 side is done with a slot; ResetCamera empties the ring (resize,
// target change).
//
// All methods are serialised by one mutex; nothing waits on the GPU.
#include <windows.h>
#include <d3d11_4.h>
#include <wrl/client.h>

#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <unordered_map>

#include "camera_ring.h"
#include "fg_policy.h"
#include "frame_constants.h"
#include "hudless.h"
#include "ngx_hook.h"

namespace sfg {

class CaptureSlots;
class FencePair;
class Probe;

struct FrameCapture {
    uint32_t evaluates = 0;   // qualifying evaluates since the previous Present
    // Diagnostics (GitHub issue 10): every evaluate handed to OnEvaluate since
    // the previous Present, also those ignored for their context or device.
    uint32_t allEvaluates = 0;
    bool captured = false;    // copied into slot (ordered before the Present's signal)
    uint32_t slot = 0;        // this frame's slot (frame index mod 3)
    // renderW/H: the tag extent and the MV scale's reference size (the
    // subrect after its fallback).
    CaptureParams params;
    bool mvScaleMissing = false;
    bool forcedOff = false;  // a slot was recreated or the DLSS feature re-created
    std::string reason;      // why nothing was captured, or why the frame is forced off
    // The camera record the captured evaluate took from the ring; camera is
    // valid unless cameraMatch is None.
    CameraMatch cameraMatch = CameraMatch::None;
    CameraRecord camera{};
    // The jitter as NGX got it, before the mirroring changed its sign.
    float ngxJitterX = 0, ngxJitterY = 0;
    // The captured textures, for DLSS-G's size and format hints.
    uint32_t mvecWidth = 0, mvecHeight = 0;
    DXGI_FORMAT mvecFormat = DXGI_FORMAT_UNKNOWN;  // the slot's typed format
    // NGX OutWidth/OutHeight of the evaluated feature (0 when its create was
    // not observed), for the runtime aspect test of spec 6.10.
    uint32_t outWidth = 0, outHeight = 0;
    bool hudless = false;  // the slot also has the picture without the interface
};

class CaptureCoordinator final : public NgxEvaluateSink {
public:
    struct Deps {
        ID3D11Device* device11 = nullptr;  // the game's (native) D3D11 device
        CaptureSlots* slots = nullptr;
        FencePair* fences = nullptr;
        CameraRing* camera = nullptr;
        bool flip = true;  // mirror depth and motion vectors (config flip_inputs)
        std::function<void()> onFirstEvaluate;  // called under the coordinator's lock
        // The diagnostic first run (probe.h): every counted create and
        // evaluate, with the camera match. nullptr: off.
        Probe* probe = nullptr;
    };
    explicit CaptureCoordinator(const Deps& deps);
    ~CaptureCoordinator() override;
    CaptureCoordinator(const CaptureCoordinator&) = delete;
    CaptureCoordinator& operator=(const CaptureCoordinator&) = delete;

    void OnCreateFeature(uint64_t featureKey, const NgxCreateInfo& info) override;
    void OnEvaluate(const NgxEvaluateInputs& in) override;

    FrameCapture EndFrame();
    void NoteTagged(uint32_t slot, uint64_t progressValue);
    // Render thread, after the render pipeline and before the interface: copies
    // the bound back buffer into the slot of this frame's capture; a later call
    // in the same frame replaces it. backBuffer: BoundBackBuffer (hudless.h).
    HudlessResult CaptureHudless(ID3D11DeviceContext* ctx, const void* backBuffer, std::string* why);
    void ResetCamera();
    // The swap chain's size, which tells the main view's evaluate from others.
    void SetOutputSize(uint32_t width, uint32_t height);

private:
    bool SameDevice(ID3D11DeviceContext* ctx);
    void Capture(const NgxEvaluateInputs& in, CameraMatch match, const CameraRecord& camera);
    void LogThrottled(const std::string& what);
    // Diagnostics (GitHub issue 10), at the first evaluate whose device is
    // not the game's: the context, both devices (diag_util's description,
    // their immediate contexts, ReShade's unwrap answer), which of them owns
    // the depth and motion vectors, whether the evaluate's device is a
    // pass-through swap chain's, and once per process the modules outside the
    // Windows folder. Logging only.
    void LogDeviceMismatch(const NgxEvaluateInputs& in);

    Deps deps_;
    std::mutex mu_;
    Microsoft::WRL::ComPtr<IUnknown> native_identity_;
    ID3D11DeviceContext* checked_ctx_ = nullptr;
    bool checked_ok_ = false;
    uint64_t frame_index_ = 1;  // the bridge frame in progress
    FrameCapture frame_;
    bool create_off_ = false;  // a counted CreateFeature happened during this frame
    bool force_[3] = {};
    uint64_t last_use_[3] = {};
    std::unordered_map<uint64_t, NgxCreateInfo> creates_;
    ReasonThrottle throttle_;
    ReasonThrottle hudless_throttle_;
    bool logged_first_evaluate_ = false;
    uint32_t idle_frames_ = 0;  // frames in a row without a counted evaluate
    bool logged_first_camera_ = false;
    bool logged_first_hudless_ = false;
    uint32_t out_width_ = 0, out_height_ = 0;  // SetOutputSize
    bool frame_is_main_ = false;  // the frame's capture has the swap chain's output size
    bool logged_mismatch_ = false;  // LogDeviceMismatch ran
};

}  // namespace sfg
