#include <furi.h>
#include <furi_hal.h>
#include <furi_hal_usb.h>
#include <furi_hal_usb_cdc.h>
#include <furi_hal_vibro.h>
#include <gui/gui.h>
#include <input/input.h>
#include <infrared/worker/infrared_worker.h>
#include <infrared/worker/infrared_transmit.h>
#include <infrared/encoder_decoder/infrared.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>

#ifndef IRBRIDGE_STAGE
#define IRBRIDGE_STAGE 3
#endif
#define CDC_IF 1
#define LINE_MAX 4096
#define RAW_MAX 512

static volatile bool rx_pending = false;
static char rx_line[LINE_MAX];
static char status_text[64] = "Warte auf Signal...";
static volatile bool usb_connected = true; /* unused now (no CDC callbacks) */

static unsigned long parse_ulong(const char* p, const char** end) {
    unsigned long v = 0;
    while (*p >= '0' && *p <= '9') { v = v * 10 + (unsigned long)(*p - '0'); p++; }
    if (end) *end = p;
    return v;
}
static void append_str(char* dst, size_t cap, const char* src) {
    size_t d = strlen(dst), i = 0;
    while (src[i] && d + i < cap - 1) { dst[d + i] = src[i]; i++; }
    dst[d + i] = 0;
}
static InfraredWorker* g_ir = NULL;
static volatile bool tx_sent_flag = false;
static volatile bool shutting_down = false;
static uint32_t vibro_off_tick = 0;
static void ir_tx_sent(void* ctx) { UNUSED(ctx); tx_sent_flag = true; }
static bool has_last_sig = false;
static uint32_t last_sig_tick = 0;
static InfraredProtocol last_proto = InfraredProtocolUnknown;
static uint32_t last_addr = 0, last_cmd = 0;
static void cdc_send_str(const char* s) {
    size_t len = strlen(s);
    while (len > 0) {
        uint16_t chunk = len > CDC_DATA_SZ ? CDC_DATA_SZ : (uint16_t)len;
        furi_hal_cdc_send(CDC_IF, (uint8_t*)s, chunk);
        s += chunk;
        len -= chunk;
        furi_delay_ms(2);
    }
}

static const char* proto_name(InfraredProtocol p) {
    return infrared_get_protocol_name(p);
}
static InfraredProtocol proto_from_name(const char* n, bool* ok) {
    *ok = false;
    for (int i = 0; i < (int)InfraredProtocolMAX; i++) {
        if (strcmp(infrared_get_protocol_name((InfraredProtocol)i), n) == 0) {
            *ok = true;
            return (InfraredProtocol)i;
        }
    }
    return InfraredProtocolUnknown;
}

/* IR RX callback (worker thread): format one protocol line, no SD, no heap churn beyond stack */
static void __attribute__((unused)) ir_received(void* ctx, InfraredWorkerSignal* sig) {
    UNUSED(ctx);
    if (rx_pending) return;
    if (infrared_worker_signal_is_decoded(sig)) {
        const InfraredMessage* mm = infrared_worker_get_decoded_signal(sig);
        uint32_t now = furi_get_tick();
        if (has_last_sig && mm->protocol == last_proto && mm->address == last_addr &&
            mm->command == last_cmd && (now - last_sig_tick) < 1000) return;
        last_proto = mm->protocol; last_addr = mm->address; last_cmd = mm->command; last_sig_tick = now;
        has_last_sig = true;
    }
    if (infrared_worker_signal_is_decoded(sig)) {
        const InfraredMessage* m = infrared_worker_get_decoded_signal(sig);
        snprintf(rx_line, sizeof(rx_line),
            "LEARNED proto=%s addr=0x%08lX cmd=0x%08lX repeat=%d\r\n",
            proto_name(m->protocol), (unsigned long)m->address,
            (unsigned long)m->command, m->repeat ? 1 : 0);
    } else {
        const uint32_t* timings = NULL;
        size_t cnt = 0;
        infrared_worker_get_raw_signal(sig, &timings, &cnt);
        if (cnt > RAW_MAX) cnt = RAW_MAX;
        size_t off = snprintf(rx_line, sizeof(rx_line), "LEARNEDRAW freq=38000 duty=0.33 timings=");
        for (size_t i = 0; i < cnt && off < sizeof(rx_line) - 16; i++) {
            off += snprintf(rx_line + off, sizeof(rx_line) - off, "%s%lu%s",
                i ? "," : "", (unsigned long)timings[i], (i + 1 == cnt) ? "\r\n" : "");
        }
        if (off < sizeof(rx_line) - 3) { append_str(rx_line, sizeof(rx_line), "\r\n"); }
    }
    rx_pending = true;
}

static CdcCallbacks app_cdc_cb;
static void __attribute__((unused)) cdc_state(void* ctx, CdcState s) { UNUSED(ctx); usb_connected = (s == CdcStateConnected); }
static void __attribute__((unused)) cdc_rx_cb(void* ctx) { UNUSED(ctx); }
static void __attribute__((unused)) cdc_tx_cb(void* ctx) { UNUSED(ctx); }
static void __attribute__((unused)) cdc_ctrl(void* ctx, CdcCtrlLine l) { UNUSED(ctx); UNUSED(l); }
static void __attribute__((unused)) cdc_cfg(void* ctx, struct usb_cdc_line_coding* c) { UNUSED(ctx); UNUSED(c); }

static void __attribute__((unused)) handle_pc_line(char* line) {
    char verb[32]; verb[0] = 0;
    if (sscanf(line, "%31s", verb) != 1) return;
    if (strcmp(verb, "PING") == 0) {
        furi_hal_vibro_on(true);
        vibro_off_tick = furi_get_tick() + 150;
        cdc_send_str("PONG IRLEARN1\r\n");
    } else if (strcmp(verb, "SEND") == 0) {
        char pname[32]; unsigned long addr = 0, cmd = 0;
        if (sscanf(line, "%*s %31s %lx %lx", pname, &addr, &cmd) == 3) {
            bool ok; InfraredProtocol p = proto_from_name(pname, &ok);
            if (ok && g_ir) {
                InfraredMessage m = {.protocol = p, .address = addr, .command = cmd, .repeat = false};
                infrared_worker_rx_stop(g_ir);
                infrared_worker_set_decoded_signal(g_ir, &m);
                infrared_worker_tx_set_get_signal_callback(g_ir, infrared_worker_tx_get_signal_steady_callback, NULL);
                infrared_worker_tx_set_signal_sent_callback(g_ir, ir_tx_sent, NULL);
                tx_sent_flag = false;
                infrared_worker_tx_start(g_ir);
                for (int w = 0; w < 400 && !tx_sent_flag; w++) furi_delay_ms(5);
                infrared_worker_tx_stop(g_ir);
                infrared_worker_rx_set_received_signal_callback(g_ir, ir_received, NULL);
                infrared_worker_rx_start(g_ir);
                cdc_send_str("SEND_OK\r\n");
                snprintf(status_text, sizeof(status_text), "Gesendet: %s", pname);
                return;
            }
        }
        cdc_send_str("SEND_ERR bad SEND line\r\n");
    } else if (strcmp(verb, "SENDRAW") == 0) {
        static uint32_t timings[RAW_MAX];
        size_t n = 0;
        uint32_t freq = INFRARED_COMMON_CARRIER_FREQUENCY;
        float duty = (float)INFRARED_COMMON_DUTY_CYCLE;
        const char* cur = line + strlen(verb);
        while (*cur && n < RAW_MAX) {
            while (*cur == ' ' || *cur == ',') cur++;
            if (!*cur) break;
            if (strncmp(cur, "freq=", 5) == 0) { freq = (uint32_t)parse_ulong(cur + 5, &cur); continue; }
            if (strncmp(cur, "duty=", 5) == 0) { duty = (float)parse_ulong(cur + 5, &cur) / 100.0f; continue; }
            if (*cur == 't' && strncmp(cur, "timings=", 8) == 0) { cur += 8; continue; }
            /* duty arrives as integer percent (e.g. duty=33), see above */
            timings[n++] = (uint32_t)parse_ulong(cur, &cur);
        }
        if (n > 1 && g_ir) {
            infrared_worker_rx_stop(g_ir);
            infrared_worker_set_raw_signal(g_ir, timings, n, freq, duty);
            infrared_worker_tx_set_get_signal_callback(g_ir, infrared_worker_tx_get_signal_steady_callback, NULL);
            infrared_worker_tx_set_signal_sent_callback(g_ir, ir_tx_sent, NULL);
            tx_sent_flag = false;
            infrared_worker_tx_start(g_ir);
            for (int w = 0; w < 400 && !tx_sent_flag; w++) furi_delay_ms(5);
            infrared_worker_tx_stop(g_ir);
            infrared_worker_rx_set_received_signal_callback(g_ir, ir_received, NULL);
            infrared_worker_rx_start(g_ir);
            cdc_send_str("SEND_OK\r\n");
            snprintf(status_text, sizeof(status_text), "Rohsignal gesendet");
        } else {
            cdc_send_str("SEND_ERR bad SENDRAW line\r\n");
        }
    }
}

static void draw(Canvas* canvas, void* ctx) {
    UNUSED(ctx);
    canvas_clear(canvas);
    canvas_set_font(canvas, FontPrimary);
    canvas_draw_str(canvas, 2, 12, "IR Learn Bridge");
    canvas_set_font(canvas, FontSecondary);
    canvas_draw_str(canvas, 2, 26, "USB: PC-Link aktiv");
    canvas_draw_str(canvas, 2, 42, status_text);
    canvas_draw_str(canvas, 2, 60, "Taste der Fernbedienung");
    canvas_draw_str(canvas, 2, 60 + 12, "druecken -> direkt an PC");
    canvas_draw_str(canvas, 2, 60 - 26, "");
}

static volatile bool quit_requested = false;
static void input_cb(InputEvent* e, void* ctx) {
    UNUSED(ctx);
    if (e->type == InputTypeShort && e->key == InputKeyBack) quit_requested = true;
    if (e->type == InputTypeLong && e->key == InputKeyBack) quit_requested = true;
}

int32_t ir_learn_bridge_main(void* p) {
    UNUSED(p);
#if IRBRIDGE_STAGE >= 3
    /* Dual CDC (IF0 = PC bridge, IF1 = CLI). Switch only if not already dual. */
    if (furi_hal_usb_get_config() != &usb_cdc_dual) {
        furi_hal_usb_set_config(&usb_cdc_dual, NULL);
        furi_delay_ms(300);
    }
    furi_delay_ms(100);
    app_cdc_cb.tx_ep_callback = cdc_tx_cb;
    app_cdc_cb.rx_ep_callback = cdc_rx_cb;
    app_cdc_cb.state_callback = cdc_state;
    app_cdc_cb.ctrl_line_callback = cdc_ctrl;
    app_cdc_cb.config_callback = cdc_cfg;
    furi_hal_cdc_set_callbacks(CDC_IF, &app_cdc_cb, NULL);
#endif
#if IRBRIDGE_STAGE >= 2
    InfraredWorker* ir = infrared_worker_alloc();
    if (!ir) return 255;
    g_ir = ir;
    infrared_worker_rx_set_received_signal_callback(ir, ir_received, NULL);
    infrared_worker_rx_start(ir);
#endif

    ViewPort* vp = view_port_alloc();
    view_port_draw_callback_set(vp, draw, NULL);
    view_port_input_callback_set(vp, input_cb, NULL);
    Gui* gui = furi_record_open(RECORD_GUI);
    gui_add_view_port(gui, vp, GuiLayerFullscreen);

#if IRBRIDGE_STAGE >= 3
    cdc_send_str("HELLO IRLEARN1\r\n");
#endif

    static char pc_line[LINE_MAX];
    size_t pc_len = 0;
    while (true) {
        if (rx_pending) {
            rx_pending = false;
#if IRBRIDGE_STAGE >= 3
            cdc_send_str(rx_line);
#endif
            const char* sp = strchr(rx_line, ' ');
            snprintf(status_text, sizeof(status_text), "%.*s",
                     (int)(sp ? (size_t)(sp - rx_line) : sizeof(status_text) - 1), rx_line);
            view_port_update(vp);
        }
        uint8_t buf[64];
#if IRBRIDGE_STAGE >= 3
        int32_t got = furi_hal_cdc_receive(CDC_IF, buf, sizeof(buf));
#else
        int32_t got = 0;
        UNUSED(buf);
#endif
        if (got > 0) {
            for (int32_t i = 0; i < got; i++) {
                char c = (char)buf[i];
                if (c == '\n' || c == '\r') {
                    if (pc_len) { pc_line[pc_len] = 0; handle_pc_line(pc_line); pc_len = 0; view_port_update(vp); }
                } else if (pc_len < sizeof(pc_line) - 1) {
                    pc_line[pc_len++] = c;
                }
            }
        }
        if (vibro_off_tick && (int32_t)(furi_get_tick() - vibro_off_tick) >= 0) {
            furi_hal_vibro_on(false);
            vibro_off_tick = 0;
        }
        furi_delay_ms(10);
        if (quit_requested) break;
    }
#if IRBRIDGE_STAGE >= 3
    furi_hal_cdc_set_callbacks(CDC_IF, NULL, NULL);
#endif
#if IRBRIDGE_STAGE >= 2
    shutting_down = true;
    furi_hal_vibro_on(false);
    infrared_worker_rx_stop(ir);
    infrared_worker_free(ir);
    g_ir = NULL;
#endif
    gui_remove_view_port(gui, vp);
    view_port_free(vp);
    furi_record_close(RECORD_GUI);
    /* Leave USB in dual mode; next start reuses it (see above). */
    return 0;
}
