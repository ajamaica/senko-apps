#include <metal_stdlib>
using namespace metal;

// The terminal grid: one quad per cell, drawn by TerminalGridRenderer.

/// `TerminalGridCell`, 20 bytes.
struct Cell {
    ushort2 position;
    ushort2 atlas;
    uint foreground;
    uint background;
    uint flags;
};

/// `TerminalGridUniforms`, 32 bytes. Everything is in pixels.
struct Uniforms {
    float2 cell;
    float2 viewport;
    float2 origin;
    float scale;
    float pad;
};

/// `TerminalGridFlag`.
constant uint widthMask = 3;
constant uint colourGlyph = 4;
constant uint underline = 8;
constant uint strikethrough = 16;
constant uint hasGlyph = 32;
constant uint link = 64;
constant uint cursorBlock = 128;
constant uint cursorUnderline = 256;
constant uint cursorBar = 512;
constant uint rightHalf = 1024;

struct CellFragment {
    float4 position [[position]];
    float2 atlas;
    float2 local;
    float3 foreground [[flat]];
    float3 background [[flat]];
    uint flags [[flat]];
};

static float3 unpack(uint colour) {
    return float3(colour & 255, (colour >> 8) & 255, (colour >> 16) & 255) / 255.0;
}

vertex CellFragment cell_vertex(uint vertexIndex [[vertex_id]], uint cellIndex [[instance_id]],
                                const device Cell *cells [[buffer(0)]],
                                constant Uniforms &uniforms [[buffer(1)]]) {
    const float2 corners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };
    Cell cell = cells[cellIndex];
    float2 size = uniforms.cell * float2(max(cell.flags & widthMask, 1u), 1);
    float2 local = corners[vertexIndex] * size;
    float2 pixel = uniforms.origin + float2(cell.position) * uniforms.cell + local;

    CellFragment out;
    out.position = float4(pixel.x / uniforms.viewport.x * 2 - 1, 1 - pixel.y / uniforms.viewport.y * 2, 0, 1);
    out.atlas = float2(cell.atlas) + local;
    if (cell.flags & rightHalf) {
        out.atlas.x += uniforms.cell.x;
    }
    out.local = local;
    out.foreground = unpack(cell.foreground);
    out.background = unpack(cell.background);
    out.flags = cell.flags;
    return out;
}

fragment float4 cell_fragment(CellFragment in [[stage_in]],
                              texture2d<float> atlas [[texture(0)]],
                              constant Uniforms &uniforms [[buffer(1)]]) {
    float height = uniforms.cell.y;
    float line = max(1.0, uniforms.scale);
    float3 colour = in.background;

    if (in.flags & hasGlyph) {
        float4 glyph = atlas.read(uint2(in.atlas));
        // Colour glyphs are premultiplied; the others are a mask.
        colour = (in.flags & colourGlyph) ? glyph.rgb + colour * (1 - glyph.a)
                                          : mix(colour, in.foreground, glyph.a);
    }
    if ((in.flags & (underline | link)) && in.local.y >= height - 2 * line && in.local.y < height - line) {
        colour = in.foreground;
    }
    if ((in.flags & strikethrough) && in.local.y >= height * 0.5 && in.local.y < height * 0.5 + line) {
        colour = in.foreground;
    }
    // The cursor lies over the finished cell, one column wide.
    bool inFirstColumn = in.local.x < uniforms.cell.x;
    if ((in.flags & cursorBlock) && inFirstColumn) {
        colour = mix(colour, float3(1), 0.5);
    }
    if ((in.flags & cursorUnderline) && inFirstColumn && in.local.y >= height - 2 * line) {
        colour = float3(1);
    }
    if ((in.flags & cursorBar) && in.local.x < 2 * line) {
        colour = float3(1);
    }
    return float4(colour, 1);
}
