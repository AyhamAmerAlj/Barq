// جسر بسيط بين Swift ومكتبة chiaki-ng
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    char nickname[33];
    uint8_t regist_key[16];
    uint8_t rp_key[16];
    uint32_t rp_key_type;
    uint8_t mac[6];
    char error[256];
} BQHost;

// تسجيل على PS5. تنتظر حتى ينتهي، فلا تُستدعى من الخيط الرئيسي
bool bq_register(const char *ip, const uint8_t *account_id, uint32_t pin, BQHost *out);
