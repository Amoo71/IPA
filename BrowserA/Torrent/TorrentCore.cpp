#include "TorrentCore.h"

#include <libtorrent/add_torrent_params.hpp>
#include <libtorrent/alert_types.hpp>
#include <libtorrent/hex.hpp>
#include <libtorrent/load_torrent.hpp>
#include <libtorrent/magnet_uri.hpp>
#include <libtorrent/read_resume_data.hpp>
#include <libtorrent/session.hpp>
#include <libtorrent/session_params.hpp>
#include <libtorrent/torrent_flags.hpp>
#include <libtorrent/torrent_info.hpp>
#include <libtorrent/torrent_status.hpp>
#include <libtorrent/write_resume_data.hpp>

#include <atomic>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <dirent.h>
#include <fstream>
#include <iterator>
#include <map>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

namespace lt = libtorrent;

namespace {

std::mutex mtx;
std::unique_ptr<lt::session> ses;
std::string state_dir;
std::thread pump;
std::atomic<bool> running{false};
bool seed_after = false;

std::string hex(lt::info_hash_t const &h) {
    std::ostringstream s;
    s << h.get_best();
    return s.str();
}

std::string esc(std::string const &in) {
    std::string o = "\"";
    for (unsigned char c : in) {
        if (c == '"' || c == '\\') { o += '\\'; o += char(c); }
        else if (c < 0x20) { char b[8]; std::snprintf(b, sizeof b, "\\u%04x", c); o += b; }
        else o += char(c);
    }
    return o + "\"";
}

char *dup(std::string const &s) {
    char *p = static_cast<char *>(std::malloc(s.size() + 1));
    std::memcpy(p, s.c_str(), s.size() + 1);
    return p;
}

std::vector<char> read_file(std::string const &p) {
    std::ifstream f(p, std::ios::binary);
    return {std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
}

/// Written next to the target and renamed, so a killed app never leaves half a file.
void write_file(std::string const &p, std::vector<char> const &d) {
    std::string tmp = p + ".tmp";
    {
        std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
        f.write(d.data(), std::streamsize(d.size()));
        if (!f) return;
    }
    std::rename(tmp.c_str(), p.c_str());
}

lt::torrent_handle find(std::string const &h) {
    if (ses) for (auto &t : ses->get_torrents()) if (hex(t.info_hashes()) == h) return t;
    return {};
}

void on_alerts() {
    std::vector<lt::alert *> alerts;
    ses->pop_alerts(&alerts);
    for (auto *a : alerts) {
        if (auto *rd = lt::alert_cast<lt::save_resume_data_alert>(a)) {
            write_file(state_dir + "/" + hex(rd->params.info_hashes) + ".resume", lt::write_resume_data_buf(rd->params));
        } else if (auto *md = lt::alert_cast<lt::metadata_received_alert>(a)) {
            md->handle.save_resume_data(lt::torrent_handle::save_info_dict);
        } else if (auto *fi = lt::alert_cast<lt::torrent_finished_alert>(a)) {
            fi->handle.save_resume_data(lt::torrent_handle::save_info_dict);
            if (!seed_after) {
                fi->handle.unset_flags(lt::torrent_flags::auto_managed);
                fi->handle.pause();
            }
        }
    }
}

void save_all() {
    if (!ses) return;
    for (auto &t : ses->get_torrents())
        if (t.is_valid() && t.need_save_resume_data()) t.save_resume_data(lt::torrent_handle::save_info_dict);
    write_file(state_dir + "/session.dat", lt::write_session_params_buf(ses->session_state(lt::session::save_dht_state)));
}

lt::settings_pack settings() {
    lt::settings_pack p;
    p.set_int(lt::settings_pack::alert_mask, lt::alert_category::status | lt::alert_category::error | lt::alert_category::storage);
    p.set_str(lt::settings_pack::user_agent, "libtorrent/" LIBTORRENT_VERSION);
    p.set_str(lt::settings_pack::listen_interfaces, "0.0.0.0:6881,[::]:6881");
    p.set_str(lt::settings_pack::dht_bootstrap_nodes, "dht.libtorrent.org:25401,router.bittorrent.com:6881,dht.transmissionbt.com:6881,router.utorrent.com:6881");
    p.set_bool(lt::settings_pack::enable_dht, true);
    p.set_bool(lt::settings_pack::enable_lsd, true);
    p.set_bool(lt::settings_pack::enable_upnp, true);
    p.set_bool(lt::settings_pack::enable_natpmp, true);
    p.set_bool(lt::settings_pack::announce_to_all_trackers, true);
    p.set_bool(lt::settings_pack::announce_to_all_tiers, true);
    // quick start: many connection attempts at once, short waits for dead peers
    p.set_int(lt::settings_pack::connections_limit, 220);
    p.set_int(lt::settings_pack::connection_speed, 60);
    p.set_int(lt::settings_pack::torrent_connect_boost, 60);
    p.set_int(lt::settings_pack::peer_connect_timeout, 8);
    p.set_int(lt::settings_pack::request_queue_time, 4);
    p.set_int(lt::settings_pack::max_out_request_queue, 900);
    p.set_int(lt::settings_pack::whole_pieces_threshold, 5);
    p.set_int(lt::settings_pack::unchoke_slots_limit, 8);
    p.set_int(lt::settings_pack::active_downloads, 4);
    p.set_int(lt::settings_pack::active_seeds, 2);
    p.set_int(lt::settings_pack::active_limit, 8);
    // phone memory: bounded write queue, short send buffers
    p.set_int(lt::settings_pack::max_queued_disk_bytes, 16 * 1024 * 1024);
    p.set_int(lt::settings_pack::send_buffer_watermark, 512 * 1024);
    p.set_int(lt::settings_pack::file_pool_size, 24);
    p.set_int(lt::settings_pack::alert_queue_size, 2000);
    return p;
}

}  // namespace

void ba_bt_start(const char *sd, const char *) {
    std::lock_guard<std::mutex> l(mtx);
    if (ses) return;
    state_dir = sd;
    lt::session_params params;
    auto saved = read_file(state_dir + "/session.dat");
    if (!saved.empty()) {
        try { params = lt::read_session_params(saved, lt::session::save_dht_state); } catch (std::exception const &) {}
    }
    params.settings = settings();
    ses = std::make_unique<lt::session>(std::move(params));

    if (DIR *d = opendir(sd)) {
        while (dirent *e = readdir(d)) {
            std::string n = e->d_name;
            if (n.size() < 8 || n.substr(n.size() - 7) != ".resume") continue;
            lt::error_code ec;
            auto atp = lt::read_resume_data(read_file(state_dir + "/" + n), ec);
            if (!ec) ses->async_add_torrent(std::move(atp));
        }
        closedir(d);
    }
    running = true;
    pump = std::thread([] {
        int n = 0;
        while (running) {
            std::this_thread::sleep_for(std::chrono::milliseconds(500));
            std::lock_guard<std::mutex> g(mtx);
            if (!ses) break;
            on_alerts();
            if (++n % 120 == 0) save_all();         // once a minute
        }
    });
}

void ba_bt_save(void) {
    std::lock_guard<std::mutex> l(mtx);
    save_all();
}

void ba_bt_stop(void) {
    running = false;
    if (pump.joinable()) pump.join();
    std::lock_guard<std::mutex> l(mtx);
    if (!ses) return;
    ses->pause();
    int waiting = 0;
    for (auto &t : ses->get_torrents())
        if (t.is_valid()) { t.save_resume_data(lt::torrent_handle::save_info_dict); ++waiting; }
    auto end = std::chrono::steady_clock::now() + std::chrono::seconds(3);
    while (waiting > 0 && std::chrono::steady_clock::now() < end) {
        if (!ses->wait_for_alert(std::chrono::milliseconds(300))) continue;
        std::vector<lt::alert *> alerts;
        ses->pop_alerts(&alerts);
        for (auto *a : alerts) {
            if (auto *rd = lt::alert_cast<lt::save_resume_data_alert>(a)) {
                write_file(state_dir + "/" + hex(rd->params.info_hashes) + ".resume", lt::write_resume_data_buf(rd->params));
                --waiting;
            } else if (lt::alert_cast<lt::save_resume_data_failed_alert>(a)) --waiting;
        }
    }
    write_file(state_dir + "/session.dat", lt::write_session_params_buf(ses->session_state(lt::session::save_dht_state)));
    ses.reset();
}

char *ba_bt_add(const char *what, const char *save_dir) {
    std::lock_guard<std::mutex> l(mtx);
    if (!ses) return dup("!not running");
    try {
        std::string s = what;
        lt::add_torrent_params p = s.rfind("magnet:", 0) == 0 ? lt::parse_magnet_uri(s) : lt::load_torrent_file(s);
        p.save_path = save_dir;
        std::string h = hex(p.info_hashes);
        if (auto old = find(h); old.is_valid()) {      // already there: go on with it
            old.set_flags(lt::torrent_flags::auto_managed);
            old.resume();
            return dup(h);
        }
        auto t = ses->add_torrent(std::move(p));
        t.save_resume_data(lt::torrent_handle::save_info_dict);
        return dup(h);
    } catch (std::exception const &e) {
        return dup(std::string("!") + e.what());
    }
}

void ba_bt_remove(const char *hash, int del) {
    std::lock_guard<std::mutex> l(mtx);
    auto t = find(hash);
    if (t.is_valid()) ses->remove_torrent(t, del ? lt::session::delete_files : lt::remove_flags_t{});
    std::remove((state_dir + "/" + hash + ".resume").c_str());
}

void ba_bt_pause(const char *hash) {
    std::lock_guard<std::mutex> l(mtx);
    auto t = find(hash);
    if (!t.is_valid()) return;
    t.unset_flags(lt::torrent_flags::auto_managed);     // else the queue starts it again
    t.pause();
    t.save_resume_data(lt::torrent_handle::save_info_dict);
}

void ba_bt_resume(const char *hash) {
    std::lock_guard<std::mutex> l(mtx);
    auto t = find(hash);
    if (!t.is_valid()) return;
    t.clear_error();
    t.set_flags(lt::torrent_flags::auto_managed);
    t.resume();
}

void ba_bt_sequential(const char *hash, int on) {
    std::lock_guard<std::mutex> l(mtx);
    auto t = find(hash);
    if (!t.is_valid()) return;
    if (on) t.set_flags(lt::torrent_flags::sequential_download); else t.unset_flags(lt::torrent_flags::sequential_download);
}

void ba_bt_file_priority(const char *hash, int index, int priority) {
    std::lock_guard<std::mutex> l(mtx);
    auto t = find(hash);
    if (t.is_valid()) t.file_priority(lt::file_index_t(index), lt::download_priority_t(std::uint8_t(priority)));
}

void ba_bt_limits(int down, int up, int max_active, int seed) {
    std::lock_guard<std::mutex> l(mtx);
    seed_after = seed != 0;
    if (!ses) return;
    lt::settings_pack p;
    p.set_int(lt::settings_pack::download_rate_limit, down);
    p.set_int(lt::settings_pack::upload_rate_limit, up);
    p.set_int(lt::settings_pack::active_downloads, max_active);
    p.set_int(lt::settings_pack::active_limit, max_active + 4);
    ses->apply_settings(std::move(p));
}

char *ba_bt_list(void) {
    std::lock_guard<std::mutex> l(mtx);
    std::string out = "[";
    if (ses) {
        for (auto &t : ses->get_torrents()) {
            if (!t.is_valid()) continue;
            auto s = t.status(lt::torrent_handle::query_name | lt::torrent_handle::query_save_path);
            bool paused = bool(s.flags & lt::torrent_flags::paused);
            bool queued = paused && bool(s.flags & lt::torrent_flags::auto_managed);
            char const *state = s.errc ? "error" : s.is_finished && s.has_metadata ? (paused ? "done" : "seeding")
                : queued ? "queued" : paused ? "paused" : !s.has_metadata ? "metadata"
                : s.state == lt::torrent_status::checking_files || s.state == lt::torrent_status::checking_resume_data ? "checking" : "downloading";
            if (out.size() > 1) out += ",";
            std::ostringstream o;
            o << "{\"id\":\"" << hex(t.info_hashes()) << "\",\"name\":" << esc(s.name) << ",\"dir\":" << esc(s.save_path)
              << ",\"state\":\"" << state << "\",\"progress\":" << (s.has_metadata ? s.progress : 0.f)
              << ",\"done\":" << s.total_wanted_done << ",\"total\":" << s.total_wanted
              << ",\"down\":" << s.download_payload_rate << ",\"up\":" << s.upload_payload_rate
              << ",\"peers\":" << s.num_peers << ",\"seeds\":" << s.num_seeds
              << ",\"seq\":" << (s.flags & lt::torrent_flags::sequential_download ? "true" : "false")
              << ",\"error\":" << esc(s.errc ? s.errc.message() : "") << "}";
            out += o.str();
        }
    }
    return dup(out + "]");
}

char *ba_bt_files(const char *hash) {
    std::lock_guard<std::mutex> l(mtx);
    std::string out = "[";
    auto t = find(hash);
    if (t.is_valid()) if (auto ti = t.torrent_file()) {
        auto const &fs = ti->files();
        auto done = t.file_progress(lt::torrent_handle::piece_granularity);
        auto prio = t.get_file_priorities();
        for (auto i : fs.file_range()) {
            if (fs.pad_file_at(i)) continue;
            int n = static_cast<int>(i);
            if (out.size() > 1) out += ",";
            std::ostringstream o;
            o << "{\"i\":" << n << ",\"path\":" << esc(fs.file_path(i)) << ",\"size\":" << fs.file_size(i)
              << ",\"done\":" << (n < int(done.size()) ? done[std::size_t(n)] : 0)
              << ",\"on\":" << (n < int(prio.size()) && prio[std::size_t(n)] == lt::dont_download ? "false" : "true") << "}";
            out += o.str();
        }
    }
    return dup(out + "]");
}

void ba_bt_free(char *s) { std::free(s); }
