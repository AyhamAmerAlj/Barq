#include <chiaki/regist.h>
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
