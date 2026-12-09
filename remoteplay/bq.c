#include <chiaki/regist.h>
#include <chiaki/session.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include "bq.h"

typedef struct { BQHost *out; bool ok; } Context;

static void log_cb(ChiakiLogLevel level, const char *msg, void *user) {
    Context *c = user;
    if (level == CHIAKI_LOG_ERROR)
        snprintf(c->out->error, sizeof(c->out->error), "%s", msg);
}

static void regist_cb(ChiakiRegistEvent *event, void *user) {
    Context *c = user;
    if (event->type != CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS) return;
    ChiakiRegisteredHost *h = event->registered_host;
    memcpy(c->out->nickname, h->server_nickname, sizeof(h->server_nickname));
    memcpy(c->out->regist_key, h->rp_regist_key, sizeof(c->out->regist_key));
    memcpy(c->out->rp_key, h->rp_key, sizeof(c->out->rp_key));
    memcpy(c->out->mac, h->server_mac, sizeof(c->out->mac));
    c->out->rp_key_type = h->rp_key_type;
    c->ok = true;
}

bool bq_register(const char *ip, const uint8_t *account_id, uint32_t pin, BQHost *out) {
    memset(out, 0, sizeof(*out));
    ChiakiErrorCode err = chiaki_lib_init();
    if (err != CHIAKI_ERR_SUCCESS) {
        snprintf(out->error, sizeof(out->error), "%s", chiaki_error_string(err));
        return false;
    }
    Context context = { out, false };
    ChiakiLog log;
    chiaki_log_init(&log, CHIAKI_LOG_ALL & ~CHIAKI_LOG_VERBOSE, log_cb, &context);

    ChiakiRegistInfo info;
    memset(&info, 0, sizeof(info));
    info.target = CHIAKI_TARGET_PS5_1;
    info.host = ip;
    info.broadcast = false;
    memcpy(info.psn_account_id, account_id, CHIAKI_PSN_ACCOUNT_ID_SIZE);
    info.pin = pin;

    ChiakiRegist regist;
    memset(&regist, 0, sizeof(regist));
    err = chiaki_regist_start(&regist, &log, &info, regist_cb, &context);
    if (err != CHIAKI_ERR_SUCCESS) {
        snprintf(out->error, sizeof(out->error), "%s", chiaki_error_string(err));
        return false;
    }
    chiaki_regist_fini(&regist); // تنتظر انتهاء الخيط
    return context.ok;
}

typedef struct {
    ChiakiSession session;
    ChiakiLog log;
    BQVideo video;
    BQStatus status;
    void *user;
} Stream;

static void stream_log(ChiakiLogLevel level, const char *msg, void *user) { }

static bool video_cb(uint8_t *buf, size_t size, int32_t lost, bool recovered, void *user) {
    Stream *s = user;
    s->video(buf, size, s->user);
    return true;
}

static void event_cb(ChiakiEvent *event, void *user) {
    Stream *s = user;
    if (event->type == CHIAKI_EVENT_CONNECTED)
        s->status(true, "متصل بالبلي", s->user);
    else if (event->type == CHIAKI_EVENT_LOGIN_PIN_REQUEST)
        s->status(false, "حسابك بالبلي عليه رمز دخول. ألغه مؤقتاً ثم حاول", s->user);
    else if (event->type == CHIAKI_EVENT_QUIT)
        s->status(false, chiaki_quit_reason_string(event->quit.reason), s->user);
}

void *bq_stream_start(const char *ip, const uint8_t *regist_key, const uint8_t *rp_key,
                      BQVideo video, BQStatus status, void *user) {
    if (chiaki_lib_init() != CHIAKI_ERR_SUCCESS) return NULL;
    Stream *s = calloc(1, sizeof(Stream));
    if (!s) return NULL;
    s->video = video;
    s->status = status;
    s->user = user;
    chiaki_log_init(&s->log, CHIAKI_LOG_ERROR, stream_log, NULL);

    ChiakiConnectInfo info;
    memset(&info, 0, sizeof(info));
    info.ps5 = true;
    info.host = ip;
    memcpy(info.regist_key, regist_key, sizeof(info.regist_key));
    memcpy(info.morning, rp_key, sizeof(info.morning));
    chiaki_connect_video_profile_preset(&info.video_profile,
        CHIAKI_VIDEO_RESOLUTION_PRESET_720p, CHIAKI_VIDEO_FPS_PRESET_30);
    info.video_profile.codec = CHIAKI_CODEC_H264;
    info.video_profile_auto_downgrade = true;

    if (chiaki_session_init(&s->session, &info, &s->log) != CHIAKI_ERR_SUCCESS) {
        free(s);
        return NULL;
    }
    chiaki_session_set_event_cb(&s->session, event_cb, s);
    chiaki_session_set_video_sample_cb(&s->session, video_cb, s);
    if (chiaki_session_start(&s->session) != CHIAKI_ERR_SUCCESS) {
        chiaki_session_fini(&s->session);
        free(s);
        return NULL;
    }
    return s;
}

void bq_stream_stop(void *stream) {
    Stream *s = stream;
    chiaki_session_stop(&s->session);
    chiaki_session_join(&s->session);
    chiaki_session_fini(&s->session);
    free(s);
}
