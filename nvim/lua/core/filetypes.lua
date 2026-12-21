-- Custom filetype detection replacing third-party ftdetect plugins.
vim.filetype.add({
  extension = {
    templ = "templ",
    kage = "kage",
    zon = "zig",
    goose = "goose",
    -- GLSL shaders (Khronos glslang extensions + .glsl)
    vert = "glsl",
    tesc = "glsl",
    tese = "glsl",
    glsl = "glsl",
    geom = "glsl",
    frag = "glsl",
    comp = "glsl",
    rgen = "glsl",
    rmiss = "glsl",
    rchit = "glsl",
    rahit = "glsl",
    rint = "glsl",
    rcall = "glsl",
    -- HLSL shaders
    fx = "hlsl",
    fxc = "hlsl",
    fxh = "hlsl",
    hlsl = "hlsl",
    hlslc = "hlsl",
    hlslh = "hlsl",
  },
})
