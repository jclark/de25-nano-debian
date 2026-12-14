// A primary plane, one modeset, one page flip and shutdown.
// DMA offsets include both a GEM offset and a nonzero source origin.
static struct drm_format_info format = {DRM_FORMAT_XRGB8888, {4}, 1, 1};
static struct drm_framebuffer framebuffer = {.format = &format};
static struct drm_plane_state plane_state = {.fb = &framebuffer, .src_x = 2 << 16, .src_y = 1 << 16};
static struct drm_plane plane = {&plane_state};
static struct drm_crtc_state state;
static struct drm_pending_vblank_event event;

static void update(u32 origin, u32 offset, u32 pitch)
{
    framebuffer.gem.dma_addr = origin;
    framebuffer.offsets[0] = offset;
    framebuffer.pitches[0] = pitch;
    hdlcd_plane_atomic_update(&plane, NULL);
}

// Model the two fixed parents. gpio-mux-clock uses __clk_mux_determine_rate
// with flags zero. Use the kernel's comparison and HDLCD validation functions.
static long round_pixel_rate(unsigned long hz)
{
    const unsigned long parents[] = {148500000, 74250000};
    unsigned long best = 0;
    for (unsigned i = 0; i < ARRAY_SIZE(parents); i++)
        if (mux_is_better_rate(hz, parents[i], best, 0))
            best = parents[i];
    return best ? (long)best : -EINVAL;
}

static void check_rates(void)
{
    for (int khz = 27000; khz <= 165000; khz++) {
        struct drm_display_mode mode = {.clock = khz};
        bool valid = (74250 <= khz && khz <= 74324) || (148500 <= khz && khz <= 148648);
        if ((hdlcd_crtc_mode_valid(&display.crtc, &mode) == MODE_OK) != valid) abort();
    }
}

void start(u32 w, u32 h, u32 flags, u32 pitch, int khz)
{
    display.crtc = (struct drm_crtc){&state, &plane};
    check_rates();
    state.adjusted_mode = (struct drm_display_mode){
        w, w+9, w+16, w+32, h, h+2, h+5, h+9,
        (flags & 1 ? DRM_MODE_FLAG_PVSYNC : 0) | (flags & 2 ? DRM_MODE_FLAG_PHSYNC : 0), khz, khz
    };
    plane_state.dst = h;
#ifdef CONFIG_DEBUG_FS
    observe('G', HDLCD_DEBUG_INT_MASK);
#else
    observe('G', 0);
#endif
    if (probe(&display)) abort();
    update(0x1000, 20, pitch);
    hdlcd_crtc_atomic_enable(&display.crtc, NULL);
}

void arm_flip(void)
{
    state.event = &event;
    hdlcd_crtc_atomic_begin(&display.crtc, NULL);
}

void finish_flip(u32 pitch)
{
    update(0x120000, 12, pitch);
}

void service(void) { hdlcd_irq(0, &display); }
void stop(void)
{
    hdlcd_crtc_atomic_disable(&display.crtc, NULL);
    if (display.clk) abort();
    hdlcd_irq_uninstall(&display);
}
