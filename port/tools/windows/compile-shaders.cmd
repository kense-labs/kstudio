@echo off
setlocal
for %%s in (monochrome_sprite opaque_quad path_tile polychrome_sprite quad shadow subpixel_sprite underline) do (
  fxc.exe /T vs_4_1 /E %%s_vertex /Fh %%s_vs.h /Vn %%s_VERTEX_BYTES /O3 shader.hlsl || exit /b 1
  fxc.exe /T ps_4_1 /E %%s_fragment /Fh %%s_ps.h /Vn %%s_FRAGMENT_BYTES /O3 shader.hlsl || exit /b 1
)
