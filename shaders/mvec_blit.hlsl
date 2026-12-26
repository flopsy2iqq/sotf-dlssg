// The motion vectors of the capture slots when they are mirrored top to
// bottom (see depth_blit.hlsl). The values stay as they are: the sign change
// of y goes into Streamline's mvecScale.
cbuffer Region : register(b0) {
    uint2 size;
    uint flip;
    uint unused;
};
Texture2D<float4> src : register(t0);
RWTexture2D<float4> dst : register(u0);

[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    if (any(id.xy >= size)) return;
    const uint y = flip ? size.y - 1 - id.y : id.y;
    dst[id.xy] = src.Load(int3(id.x, y, 0));
}
