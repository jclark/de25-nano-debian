"""Build a host test from the kernel checkout, without copying C into the spec."""
from pathlib import Path
import re
import sys

linux = Path(sys.argv[1])
drm = linux / "drivers/gpu/drm"
arm = drm / "arm"
crtc = (arm / "hdlcd_crtc.c").read_text()
drv = (arm / "hdlcd_drv.c").read_text()
config = Path(sys.argv[2]).read_text().splitlines()
if "CONFIG_DRM_HDLCD=y" not in config or "CONFIG_DRM_HDLCD_SHOW_UNDERRUN=y" in config:
    sys.exit("Expected built-in HDLCD with black underrun pixels")
if not {"CONFIG_COMMON_CLK=y", "CONFIG_GPIO_ALTERA=y"}.issubset(config):
    sys.exit("Expected built-in common clock and Altera GPIO support")
if "CONFIG_DEBUG_FS=y" in config:
    print("#define CONFIG_DEBUG_FS 1")


def function(source, name):
    # Match the kernel's style (return type on the same line, closing
    # brace in column zero). Require review if a callback moves or changes.
    matches = re.findall(r"^\w[\w *]+\b" + name + r"\([^;{]*\)\n\{.*?^\}", source, re.M | re.S)
    if len(matches) != 1:
        sys.exit(f"Expected one definition of {name}")
    return matches[0]


def section(source, start, end):
    i = source.index(start)
    return source[i:source.index(end, i)]


for header, names in [("drm_mode", "DRM_MODE_FLAG_P[HV]SYNC"),
                      ("drm_fourcc", "fourcc_code|DRM_FORMAT_\\w+")]:
    text = (linux / f"include/uapi/drm/{header}.h").read_text().replace("\\\n", " ")
    for line in text.splitlines():
        if re.match(rf"#define\s+({names})\b", line) and ("fourcc_code" in line or header == "drm_mode"):
            print(line)

print('#include "shim.h"')
print(function((linux / "drivers/clk/clk.c").read_text(), "mux_is_better_rate"))
print(function(crtc, "hdlcd_crtc_mode_valid"))
print(function((drm / "drm_fb_dma_helper.c").read_text(), "drm_fb_dma_get_gem_addr"))
print(section(crtc, "static const struct {\n\tu32 fourcc;", "static int hdlcd_set_pxl_fmt"))
for name in ("enable_vblank", "disable_vblank"):
    print(function(crtc, "hdlcd_crtc_" + name))
for name in ("hdlcd_set_pxl_fmt", "hdlcd_crtc_mode_set_nofb", "hdlcd_crtc_atomic_enable",
             "hdlcd_crtc_atomic_disable", "hdlcd_crtc_atomic_begin", "hdlcd_plane_atomic_update"):
    print(function(crtc, name))
for name in ("hdlcd_irq", "hdlcd_irq_install", "hdlcd_irq_uninstall"):
    print(function(drv, name))
# Only the two hardware-facing probe fragments. No platform resource allocation.
print("static int probe(struct hdlcd_drm_private *hdlcd) { u32 version;")
print(section(function(drv, "hdlcd_load"), "version = hdlcd_read", "/* Get the optional"))
print("if (hdlcd_irq_install(hdlcd)) return -1;")
print(section(function(drv, "hdlcd_probe"), "if (hdlcd_read", "drm_mode_config_reset"))
print("return 0; }")
print('#include "exercise.h"')
