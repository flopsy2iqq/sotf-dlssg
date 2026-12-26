#pragma once
// The picture without the interface, for DLSS-G (kBufferTypeHUDLessColor).
//
// HDRP 14 draws the overlay interface itself, in the last pass of the main
// camera ("Screen Space Overlay UI"), into the back buffer that already has
// the finished picture. The bridge hooks that pass on Unity's main thread and
// records a plugin event into its command buffer, in front of the interface.
// Unity calls the event back on its render thread at exactly that point, and
// the presenter copies the bound back buffer.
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

// Unity's render thread, inside the plugin event.
class HudlessSink {
public:
    virtual ~HudlessSink() = default;
    virtual void OnBeforeInterface() = 0;
};

// Main thread, after Il2CppApi::Bind with the runtime ready. False with *error
// when a name, a signature or the function's first bytes do not fit.
bool InstallHudlessEvent(std::string* error);
void RemoveHudlessEvent();  // tests
// The presenter, on creation and before it goes away (nullptr waits for a
// running event).
void SetHudlessSink(HudlessSink* sink);
uint64_t HudlessEvents();  // plugin events that arrived

// The back buffer Unity draws into: the texture bound as render target 0 when
// it has the swap chain's size and an 8-bit RGBA or BGRA format, is not
// multisampled and is not an array.
Microsoft::WRL::ComPtr<ID3D11Texture2D> BoundBackBuffer(ID3D11DeviceContext* ctx, uint32_t width, uint32_t height,
                                                        std::string* why);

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
