// Host substitutes for DRM resources outside the portable controller.
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <errno.h>
#include <stdlib.h>
#include <video/pixel_format.h>
#include "hdlcd_regs.h"

typedef uint32_t u32, __u32;
typedef uint8_t u8;
typedef uint64_t dma_addr_t;
typedef int irqreturn_t;
struct drm_atomic_commit;
struct drm_pending_vblank_event { int unused; };
struct drm_display_mode {
    int crtc_hdisplay, crtc_hsync_start, crtc_hsync_end, crtc_htotal;
    int crtc_vdisplay, crtc_vsync_start, crtc_vsync_end, crtc_vtotal;
    int flags, crtc_clock, clock;
};
struct videomode { u32 hfront_porch, hback_porch, hsync_len, vfront_porch, vback_porch, vsync_len; };
struct drm_gem_dma_object { dma_addr_t dma_addr; };
struct drm_format_info { u32 format, char_per_block[1], hsub, vsub; };
struct drm_framebuffer {
    struct drm_format_info *format;
    struct drm_gem_dma_object gem;
    u32 pitches[1], offsets[1];
};
struct drm_plane_state { struct drm_framebuffer *fb; u32 dst, src_x, src_y; };
struct drm_plane { struct drm_plane_state *state; };
struct drm_crtc_state { struct drm_display_mode adjusted_mode; struct drm_pending_vblank_event *event; };
struct drm_crtc { struct drm_crtc_state *state; struct drm_plane *primary; };
struct hdlcd_drm_private { struct drm_crtc crtc; bool clk; };
static struct hdlcd_drm_private display;

extern u32 bus_read(u32 reg);
extern void bus_write(u32 reg, u32 value);
extern void observe(char kind, u32 value);
static inline u32 hdlcd_read(struct hdlcd_drm_private *h, u32 reg)
{
    if (h != &display) abort();
    return bus_read(reg);
}
static inline void hdlcd_write(struct hdlcd_drm_private *h, u32 reg, u32 value)
{
    if (h != &display) abort();
    bus_write(reg, value);
}
#define crtc_to_hdlcd_priv(c) (&display)
#define drm_to_hdlcd_priv(d) (&display)
#define drm_atomic_get_new_plane_state(s, p) ((p)->state)
#define drm_rect_height(d) (*(d))
#define drm_fb_dma_get_gem_obj(f, p) (&(f)->gem)
#define drm_format_info_block_width(f, p) 1
#define drm_format_info_block_height(f, p) 1
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define WARN_ON(x) (x)
#define DRM_ERROR(...) abort()
#define DRM_INFO(...) ((void)0)
#define aperture_remove_all_conflicting_devices(x) abort()
#define request_irq(...) 0
#define free_irq(...) ((void)0)
#define IRQ_HANDLED 1
#define atomic_inc(x) ((void)0)
#define spin_lock_irq(x) ((void)0)
#define spin_unlock_irq(x) ((void)0)
enum drm_mode_status { MODE_OK, MODE_NOCLOCK };
#define CLK_MUX_ROUND_CLOSEST 1
#define abs(n) labs((long)(n))
static long round_pixel_rate(unsigned long hz);
#define clk_round_rate(c, n) ((void)(c), round_pixel_rate(n))
#define clk_prepare_enable(c) ((c) = true)
#define clk_set_rate(c, n) do { if (!(c)) abort(); observe('C', (n)); } while (0)
#define clk_disable_unprepare(c) ((c) = false)
#define drm_crtc_vblank_on(c) ((void)0)
#define drm_crtc_vblank_off(c) hdlcd_crtc_disable_vblank(c)
#define drm_crtc_vblank_get(c) hdlcd_crtc_enable_vblank(c)
#define drm_crtc_arm_vblank_event(c, e) observe('A', 0)
#define drm_crtc_send_vblank_event(c, e) abort()
#define drm_crtc_handle_vblank(c) observe('V', 0)
