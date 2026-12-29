#ifndef BA_TORRENT_CORE_H
#define BA_TORRENT_CORE_H
#ifdef __cplusplus
extern "C" {
#endif

/// Thin C layer over libtorrent. Every string returned must be freed with ba_bt_free.
/// All calls are cheap and thread-safe; results are JSON.
void ba_bt_start(const char *state_dir, const char *save_dir);
void ba_bt_stop(void);                              // saves everything and ends the session
void ba_bt_save(void);                              // saves resume data (app goes to the background)
/// Magnet link or path of a .torrent file. Returns the info hash or "!message".
char *ba_bt_add(const char *magnet_or_path, const char *save_dir);
void ba_bt_remove(const char *hash, int delete_files);
void ba_bt_pause(const char *hash);
void ba_bt_resume(const char *hash);
void ba_bt_sequential(const char *hash, int on);
/// priority 0 = don't download, 1–7
void ba_bt_file_priority(const char *hash, int index, int priority);
/// bytes per second, 0 = unlimited
void ba_bt_limits(int down, int up, int max_active, int seed_after);
char *ba_bt_list(void);
char *ba_bt_files(const char *hash);
void ba_bt_free(char *s);

#ifdef __cplusplus
}
#endif
#endif
