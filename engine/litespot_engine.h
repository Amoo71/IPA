#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef void (*ls_event_cb)(int32_t kind, uint32_t value, const char *json);

void ls_set_callback(ls_event_cb cb);
int32_t ls_start(const char *cache_dir, const char *device_name, const char *access_token, int32_t bitrate);
void ls_stop(void);
int32_t ls_status(void);
char *ls_copy_error(void);
char *ls_copy_device_id(void);
char *ls_copy_log(void);
void ls_log(const char *message);
void ls_free_string(char *s);
bool ls_has_credentials(const char *cache_dir);
void ls_logout(const char *cache_dir);

int32_t ls_load_context(const char *context_uri, const char *track_uri, bool shuffle);
int32_t ls_load_tracks(const char *uris_newline_separated, uint32_t index, bool shuffle);
int32_t ls_add_to_queue(const char *uri);
int32_t ls_activate(void);
int32_t ls_play(void);
int32_t ls_pause(void);
int32_t ls_play_pause(void);
int32_t ls_next(void);
int32_t ls_prev(void);
int32_t ls_seek(uint32_t position_ms);
int32_t ls_shuffle(bool on);
int32_t ls_repeat(int32_t mode);
int32_t ls_set_volume(uint16_t volume);

uint32_t ls_render(float *left, float *right, uint32_t frames);
void ls_set_output_running(bool running);
void ls_test_tone(void);
