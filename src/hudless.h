#pragma once
// The picture without the interface, for DLSS-G (kBufferTypeHUDLessColor).
//
// The game's interface is made of overlay canvases, and Unity draws those into
// the back buffer after the render pipeline is done. (HDRP has a pass of its
// own for them, "Screen Space Overlay UI", but HDRenderPipeline.Render turns
// it on only for HDR displays: rendersUIOverlay = HDROutputIsActive().) The
// pipeline's last pass on every camera, "Set Final Target", binds the camera's
// target, which has the finished picture by then. The bridge hooks that pass on
// Unity's main thread and records a plugin event into its command buffer,
// behind the binding. Unity calls the event back on its render thread at that
// point, and the presenter copies the bound target when it is the back buffer;
// a camera that draws into a texture is passed over. With several cameras on
// the back buffer the last one counts.
//
// The copy is checked against the presented frame now and then (HudlessCheck):
// when most of the picture differs, it is not the frame without its interface,
// and the bridge goes on without it.
#include <windows.h>
#include <d3d11_4.h>
#include <wrl/client.h>

#include <cstdint>
#include <string>

namespace sfg {

enum class HudlessResult {
    Picture,      // copied
    NoFrame,      // no DLSS evaluate in this frame yet: nothing to pair it with
    OtherTarget,  // the camera draws into a texture, not into the back buffer
    Refused,      // a problem, or the check found the pictures wrong
};

// What happened since the last TakeHudlessCounts, for the probe's summary.
struct HudlessCounts {
    uint64_t passes = 0;     // runs of the hooked pass
    uint64_t noCommand = 0;  // ... of these without a command buffer to record into
    uint64_t events = 0;     // plugin events that arrived on the render thread
    uint64_t noSink = 0;     // ... of these while no presenter was there
    uint64_t pictures = 0, noFrame = 0, otherTarget = 0, refused = 0;  // HudlessResult
    std::string why;         // the last OtherTarget's or Refused's text
};

// Unity's render thread, inside the plugin event.
class HudlessSink {
public:
    virtual ~HudlessSink() = default;
    // *why: for OtherTarget and Refused.
    virtual HudlessResult OnBeforeInterface(std::string* why) = 0;
};

// Main thread, after Il2CppApi::Bind with the runtime ready. False with *error
// when a name, a signature or the function's first bytes do not fit.
bool InstallHudlessEvent(std::string* error);
void RemoveHudlessEvent();  // tests
// The presenter, on creation and before it goes away (nullptr waits for a
// running event).
void SetHudlessSink(HudlessSink* sink);
HudlessCounts TakeHudlessCounts();  // and start again from zero

// The back buffer Unity draws into: the texture bound as render target 0 when
// it is backBuffer (compared, never used; nullptr while it is not known), has
// the swap chain's size and an 8-bit RGBA or BGRA format, is not multisampled
// and is not an array. *other: a target is bound, but it is not the back buffer.
Microsoft::WRL::ComPtr<ID3D11Texture2D> BoundBackBuffer(ID3D11DeviceContext* ctx, uint32_t width, uint32_t height,
                                                        const void* backBuffer, bool* other, std::string* why);

// Compares three rows of the copy with the same rows of the presented frame.
// D3D11 immediate context only; never waits for the GPU.
class HudlessCheck {
public:
    static constexpr unsigned kEveryFrames = 60;
    static constexpr float kWrongShare = 0.6f;  // a differing share above it is a wrong picture ...
    static constexpr unsigned kWrongInARow = 5; // ... when this many checks in a row say so

    // Every frame that has a copy; starts a comparison every kEveryFrames.
    void Frame(ID3D11DeviceContext* ctx, ID3D11Texture2D* hudless, ID3D11Texture2D* presented);
    // A finished comparison: the share of pixels (0..1) that differ by more
    // than 12 of 255 in a colour channel. False when none is ready.
    bool Poll(ID3D11DeviceContext* ctx, float* differing);
    // Pure: counts the verdicts; true once the copy counts as wrong.
    bool Judge(float differing);
    bool Wrong() const { return wrong_; }
    void Reset();

private:
    bool EnsureStaging(ID3D11Texture2D* like);

    Microsoft::WRL::ComPtr<ID3D11Texture2D> staging_[2];
    uint32_t width_ = 0;
    DXGI_FORMAT format_ = DXGI_FORMAT_UNKNOWN;
    unsigned frames_ = 0;
    bool pending_ = false;
    unsigned wrong_in_a_row_ = 0;
    bool wrong_ = false;
};

}  // namespace sfg
