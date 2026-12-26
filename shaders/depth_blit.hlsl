// Depth blit for the capture slots: reads the typed SRV of the game's depth
// (R32_FLOAT, R24_UNORM_X8_TYPELESS, R16_UNORM or R32_FLOAT_X8X24_TYPELESS;
// the red channel is the depth either way) and writes the region of the slot's
// R32_FLOAT UAV, mirrored top to bottom when asked. Both textures have the
// same size; the dispatch rounds up to 8x8 groups, so threads outside the
// region return. CaptureSlots saves and restores what this binds: the compute
// shader, constant buffer slot 0, SRV slot 0 and UAV slot 0.
// Compiled at build time by fxc (cs_5_0) into a header; never at runtime.
cbuffer Region : register(b0) {
    uint2 size;  // pixels from the top left corner
    uint flip;   // 1: row y comes from row size.y - 1 - y
    uint unused;
};
Texture2D<float> src : register(t0);
RWTexture2D<float> dst : register(u0);

[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy >= size)) return;
    const uint y = flip ? size.y - 1 - id.y : id.y;
    dst[id.xy] = src.Load(int3(id.x, y, 0));
}
