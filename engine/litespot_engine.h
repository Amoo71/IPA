#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef void (*ls_event_cb)(int32_t kind, uint32_t position_ms);

void ls_set_callback(ls_event_cb cb);
int32_t ls_start(const char *cache_dir, const char *device_name, const char *access_token, int32_t bitrate);
void ls_stop(void);
int32_t ls_status(void);
char *ls_copy_error(void);
char *ls_copy_device_id(void);
char *ls_copy_log(void);
void ls_free_string(char *s);
bool ls_has_credentials(const char *cache_dir);
void ls_logout(const char *cache_dir);
int32_t ls_activate(void);
int32_t ls_play(void);
int32_t ls_pause(void);
int32_t ls_play_pause(void);
int32_t ls_next(void);
int32_t ls_prev(void);
int32_t ls_seek(uint32_t position_ms);
uint32_t ls_render(float *left, float *right, uint32_t frames);
