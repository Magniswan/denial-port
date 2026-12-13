// Adapted from the RK3562 Flutter AMR's exclusive display supervisor.
// No service/configuration files are changed. A separate recovery process
// restores the original guardian even if this supervisor is killed.
#include "session_policy.h"
#include <sys/file.h>
#include <sched.h>
#include <sys/mount.h>
#include <sys/ioctl.h>
#include <sys/inotify.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <poll.h>
#include <fcntl.h>
#include <glob.h>
#include <signal.h>
#include <unistd.h>
#include <algorithm>
#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <chrono>
#include <iterator>

namespace {
volatile sig_atomic_t stopping = 0;
volatile sig_atomic_t stop_signal_number = 0;
void stop_signal(int number) { stop_signal_number = number; stopping = 1; }
int runner_exit_code(pid_t waited, int status) {
  if (waited <= 0) return 98;
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
  return 98;
}
long long now_ms() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now().time_since_epoch()).count();
}
std::string read_file(const std::string& path);

// 板型判定：默认支持 Orange；安装配置里带了 DENIAL_DEVICE_COMPATIBLE 时以它为准，
// 这样同一份监督器可以服务多种机型，不需要为每种机型单独编一个二进制。
bool board_supported() {
  const std::string compatible = read_file("/proc/device-tree/compatible");
  if (const char* configured = std::getenv("DENIAL_DEVICE_COMPATIBLE")) {
    if (configured[0]) return compatible.find(configured) != std::string::npos;
  }
  return compatible.find("rockchip,rk3562-orange") != std::string::npos ||
         compatible.find("rockchip,rk3562-melon") != std::string::npos;
}

// 同一块板子的输入设备 by-path 命名会因 udev / busybox 不同而不同，取第一个存在的。
const char* first_present(std::initializer_list<const char*> candidates) {
  for (const char* path : candidates) {
    if (path && !access(path, F_OK)) return path;
  }
  return *candidates.begin();
}

std::string read_file(const std::string& path) {
  std::ifstream in(path.c_str());
  return std::string(std::istreambuf_iterator<char>(in), {});
}
bool write_file(const std::string& path, const std::string& value) {
  int fd = open(path.c_str(), O_WRONLY | O_CLOEXEC);
  if (fd < 0) return false;
  bool ok = write(fd, value.data(), value.size()) == static_cast<ssize_t>(value.size());
  close(fd);
  return ok;
}
struct Process {
  pid_t pid = -1, parent = -1;
  unsigned long long start = 0;
  char state = 0;
};
Process process(pid_t pid) {
  Process result;
  std::string stat = read_file("/proc/" + std::to_string(pid) + "/stat");
  size_t end = stat.rfind(')');
  if (end == std::string::npos) return result;
  std::istringstream in(stat.substr(end + 2));
  in >> result.state >> result.parent;
  std::string field;
  for (int number = 5; number < 22; ++number) in >> field;
  if (in >> result.start) result.pid = pid;
  return result;
}
bool same(const Process& p) {
  Process live = process(p.pid);
  return p.pid > 1 && p.start && live.start == p.start;
}
bool alive(const Process& p) { return same(p) && process(p.pid).state != 'Z'; }
bool send_signal(const Process& p, int sig) {
  return same(p) && kill(p.pid, sig) == 0;
}
bool command_is(const Process& p, const char* command) {
  std::string cmd = read_file("/proc/" + std::to_string(p.pid) + "/cmdline");
  return cmd.find(command) != std::string::npos;
}
bool matches_exe(const Process& p, const char* path) {
  char target[256] = {};
  auto exe = "/proc/" + std::to_string(p.pid) + "/exe";
  return readlink(exe.c_str(), target, sizeof(target) - 1) > 0 && !strcmp(target, path);
}
bool stopped(const Process& p) { char s = process(p.pid).state; return s == 'T' || s == 't'; }
bool pause_process(const Process& p) {
  if (!send_signal(p, SIGSTOP)) return false;
  for (int i = 0; i < 100; ++i) {
    if (stopped(p)) return true;
    usleep(10000);
  }
  return false;
}
Process firmware_idle_process() {
  glob_t entries = {};
  Process idle;
  if (glob("/proc/[0-9]*", 0, nullptr, &entries) == 0) {
    for (size_t i = 0; i < entries.gl_pathc; ++i) {
      const char* name = strrchr(entries.gl_pathv[i], '/');
      Process candidate = process(std::atoi(name + 1));
      if (!matches_exe(candidate, "/usr/bin/input-event-daemon") ||
          !alive(candidate) || stopped(candidate)) continue;
      // This supervisor is restricted to the Orange firmware. Its idle daemon
      // otherwise runs hal-screen/freq_adj and powers both radios off after
      // 1200 seconds, independently of KMS and background audio activity.
      if (idle.pid > 1) { idle = Process{}; break; }
      idle = candidate;
    }
  }
  globfree(&entries);
  return idle;
}
void restore_firmware_idle(const Process& idle) {
  if (!stopped(idle)) return;
  // Firmware uses USR1 to reload its unchanged configuration and reset idle
  // accounting. Queue that before CONT so time spent in Denial is not idle
  // time in the restored stock session.
  send_signal(idle, SIGUSR1);
  if (send_signal(idle, SIGCONT))
    std::fprintf(stderr, "DENIAL_FIRMWARE_IDLE restored pid=%d\n", idle.pid);
}
// 部分机型（如 melon）的系统界面由 weston 合成，它独自持有 DRM master。
// 交接时必须真正结束 weston（SIGSTOP 不会释放 fd），退出时再按原参数拉起。
Process weston_process() {
  glob_t entries = {};
  Process found;
  if (glob("/proc/[0-9]*", 0, nullptr, &entries) == 0) {
    for (size_t i = 0; i < entries.gl_pathc; ++i) {
      const char* name = strrchr(entries.gl_pathv[i], '/');
      Process candidate = process(std::atoi(name + 1));
      if (!matches_exe(candidate, "/usr/bin/weston") ||
          !alive(candidate) || stopped(candidate)) continue;
      if (found.pid > 1) { found = Process{}; break; }
      found = candidate;
    }
  }
  globfree(&entries);
  return found;
}

void restart_weston() {
  if (access("/usr/bin/weston", X_OK)) return;
  pid_t child = fork();
  if (child != 0) return;
  setsid();
  // 恢复的 weston 会继承本会话打开的所有 fd（包括启动器的 lock fd），
  // 那样锁会一直被它占着，后续安装/更新全部报"另一项任务正在进行"。
  for (int fd = 3; fd < 1024; ++fd) close(fd);
  setenv("XDG_RUNTIME_DIR", "/var/run", 1);
  setenv("LD_LIBRARY_PATH", "/lib32:", 1);
  int null_fd = open("/dev/null", O_RDWR);
  if (null_fd >= 0) {
    dup2(null_fd, 0); dup2(null_fd, 1); dup2(null_fd, 2);
    if (null_fd > 2) close(null_fd);
  }
  execl("/usr/bin/weston", "weston", "--debug", "-B=drm-backend.so", "--idle-time=0", (char*)nullptr);
  _exit(127);
}

// 侧边音量键：读固件音量后按 5 的步长调整，并交给 board 音量脚本落地
// （脚本同时同步桌面 PipeWire 音量，固件音量只影响原厂应用）。
int read_speaker_volume() {
  FILE* pipe = popen("/usr/bin/sys_config spk_volume 2>/dev/null", "r");
  if (!pipe) return -1;
  int value = -1;
  if (std::fscanf(pipe, "%d", &value) != 1) value = -1;
  pclose(pipe);
  return (value >= 0 && value <= 100) ? value : -1;
}

void set_speaker_volume(const char* assets, int value) {
  if (!assets || !*assets) return;
  const std::string script = std::string(assets) + "/pen-system-volume.sh";
  if (access(script.c_str(), X_OK)) return;
  pid_t child = fork();
  if (child != 0) return;
  // 会话内固件音量会和 ALSA 混音器互相覆盖，导致按键后数值来回跳；
  // 这里只改桌面音量，退出会话时再由 run-denial.sh 写回固件。
  setenv("DENIAL_VOLUME_PULSE_ONLY", "1", 1);
  const std::string level = std::to_string(value);
  execl("/bin/sh", "sh", script.c_str(), "set", level.c_str(), (char*)nullptr);
  _exit(127);
}

// 固件音量是异步写入的（hal-audio 约 2 秒），这里用本地缓存做步进，
// 否则快速连按时每次都会读到旧值，表现为"按了但加不上去"。
int read_desktop_volume(const char* assets) {
  if (!assets || !*assets) return -1;
  const std::string script = std::string(assets) + "/pen-system-volume.sh get-desktop";
  FILE* pipe = popen(script.c_str(), "r");
  if (!pipe) return -1;
  int value = -1;
  if (std::fscanf(pipe, "%d", &value) != 1) value = -1;
  pclose(pipe);
  return (value >= 0 && value <= 100) ? value : -1;
}

void adjust_speaker_volume(const char* assets, int delta, int& cached) {
  // 触屏或设置里调过音量时，缓存是旧的；以桌面音量为准做步进
  const int desktop = read_desktop_volume(assets);
  if (desktop >= 0) cached = desktop;
  if (cached < 0) cached = delta > 0 ? 0 : 100;
  int next = cached + delta;
  if (next < 0) next = 0;
  if (next > 100) next = 100;
  if (next == cached) return;
  const int previous = cached;
  cached = next;
  set_speaker_volume(assets, next);
  std::fprintf(stderr, "DENIAL_VOLUME %d -> %d\n", previous, next);
}

bool wait_dead(const Process& p, int timeout_ms) {
  long long deadline = now_ms() + timeout_ms;
  while (alive(p) && now_ms() < deadline) usleep(20000);
  return !alive(p);
}
void stop_runner(const Process& runner) {
  if (!same(runner)) return;
  // The child creates its own group before exec. Never signal a numeric group
  // unless its leader still matches the recorded start time.
  kill(-runner.pid, SIGCONT);
  kill(-runner.pid, SIGTERM);
  long long deadline = now_ms() + 8000;
  while (kill(-runner.pid, 0) == 0 && now_ms() < deadline) {
    // A zombie wrapper may still have live descendants in its group.
    if (!alive(runner)) { usleep(200000); break; }
    usleep(20000);
  }
  if (same(runner) && kill(-runner.pid, 0) == 0) {
    std::fprintf(stderr, "DENIAL_SESSION_RUNNER_KILL pid=%d signal=%d\n", runner.pid, SIGKILL);
    kill(-runner.pid, SIGKILL);
  }
}
std::string backlight_path() {
  if (const char* path = std::getenv("DENIAL_BACKLIGHT")) return path;
  glob_t candidates = {};
  std::string path;
  if (glob("/sys/class/backlight/*", 0, nullptr, &candidates) == 0 &&
      candidates.gl_pathc == 1) path = candidates.gl_pathv[0];
  globfree(&candidates);
  return path;
}
void screen_restore(const std::string& backlight, int brightness) {
  write_file(backlight + "/bl_power", "0\n");
  write_file(backlight + "/brightness", std::to_string(brightness) + "\n");
}
struct HynitronPanel {
  std::string device, suspend, dpms, backlight;

  void resume_touch_if_awake() const {
    if (read_file(suspend) != "1\n" || access(device.c_str(), F_OK) ||
        read_file(dpms) != "On\n" || read_file(backlight + "/bl_power") != "0\n" ||
        std::atoi(read_file(backlight + "/actual_brightness").c_str()) <= 0) return;
    if (write_file(suspend, "0\n")) std::fprintf(stderr, "DENIAL_TOUCH_RESUMED\n");
  }
};

struct TouchWakeChecks {
  long long next_ms = 0, fast_until_ms = 0;
  static constexpr int retry_ms = 150;

  void note_transition(long long now) {
    fast_until_ms = now + 4000;
    next_ms = std::min(next_ms, now + retry_ms);
  }

  bool take_due(long long now) {
    if (now < next_ms) return false;
    // KMS and driver changes inside the kernel need not emit inotify events.
    // Keep a slow check on the existing liveness timer after wake settles.
    next_ms = now + (now < fast_until_ms ? retry_ms : 5000);
    return true;
  }
};
int key_device(const char* path, const char* expected_name, unsigned key) {
  int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) return -1;
  char name[128] = {};
  unsigned char bits[(KEY_MAX + 8) / 8] = {};
  if (ioctl(fd, EVIOCGNAME(sizeof(name)), name) < 0 ||
      (expected_name && std::strcmp(name, expected_name)) ||
      ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(bits)), bits) < 0 ||
      !(bits[key / 8] & (1 << (key % 8)))) {
    close(fd);
    return -1;
  }
  return fd;
}
bool touch_file(const std::string& path) {
  int fd = open(path.c_str(), O_CREAT | O_WRONLY | O_CLOEXEC, 0600);
  if (fd < 0) return false;
  close(fd);
  return true;
}
void recover_bluetooth(const std::string& runner_script, const std::string& journal) {
  if (access(journal.c_str(), F_OK)) return;
  const std::string script = runner_script.substr(0, runner_script.rfind('/') + 1) + "bluetooth-runtime.sh";
  pid_t child = fork();
  if (child == 0) {
    setenv("DENIAL_BLUETOOTH_RECOVERY", "1", 1);
    execl("/bin/sh", "sh", script.c_str(), journal.c_str(), static_cast<char*>(nullptr));
    _exit(127);
  }
  int status = 0;
  pid_t waited = -1;
  if (child > 0) {
    do { waited = waitpid(child, &status, 0); } while (waited < 0 && errno == EINTR);
  }
  if (waited < 0 || !WIFEXITED(status) || WEXITSTATUS(status) != 0)
    std::fprintf(stderr, "DENIAL_BLUETOOTH could not restore stock radio state\n");
}


void recover(int pipe_fd, Process miniapp, Process wrapper, Process guardian,
             Process firmware_idle, Process weston,
             const HynitronPanel& panel, int brightness, int lock_fd,
             const std::string& runner_script, const std::string& bluetooth_journal) {
  setsid();
  signal(SIGINT, SIG_IGN);
  signal(SIGTERM, SIG_IGN);
  Process runner;
  size_t received = 0;
  while (received < sizeof(runner)) {
    ssize_t n = read(pipe_fd, reinterpret_cast<char*>(&runner) + received,
                     sizeof(runner) - received);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) break;
    received += static_cast<size_t>(n);
  }
  char unused;
  while (read(pipe_fd, &unused, 1) < 0 && errno == EINTR) {}
  if (received == sizeof(runner)) stop_runner(runner);
  recover_bluetooth(runner_script, bluetooth_journal);
  // runDictPen counts exits and can reboot after repeated kills. Discard only
  // this stopped wrapper after its miniapp has exited, then let its original
  // guardian start a fresh wrapper. The crash counter path never executes.
  if (!alive(miniapp) && same(wrapper) && stopped(wrapper)) {
    send_signal(wrapper, SIGKILL);
    std::fprintf(stderr, "DENIAL_SESSION_WRAPPER_REPLACED pid=%d\n", wrapper.pid);
  } else if (stopped(wrapper)) {
    send_signal(wrapper, SIGCONT);
  }
  if (stopped(guardian)) send_signal(guardian, SIGCONT);
  if (weston.pid > 1 && !alive(weston)) {
    restart_weston();
    std::fprintf(stderr, "DENIAL_DISPLAY_OWNER restored\n");
  }
  screen_restore(panel.backlight, brightness);
  restore_firmware_idle(firmware_idle);
  // Only the stock display owner maintains .screen_state. Denial uses KMS.
  if (read_file("/tmp/.screen_state") == "screen_on=1\n") panel.resume_touch_if_awake();
  std::fprintf(stderr, "DENIAL_SESSION_RESTORED guardian=%d\n", guardian.pid);
  close(pipe_fd);
  close(lock_fd);
  _exit(0);
}
}  // namespace

int main(int argc, char** argv) {
  setvbuf(stderr, nullptr, _IONBF, 0);
  const long long started = now_ms();
  if (argc < 2) return 2;
  struct utsname machine = {};
  if (uname(&machine) || std::strcmp(machine.machine, "aarch64") ||
      std::strcmp(machine.release, "5.10.160") || geteuid() != 0 ||
      !board_supported()) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL unsupported device\n");
    return 92;
  }
  Process miniapp = process(getppid());
  // JSAPI execs run.sh -> this supervisor, so its parent is the live miniapp.
  Process wrapper = process(miniapp.parent);
  Process guardian = process(wrapper.parent);
  if (!matches_exe(miniapp, "/usr/bin/miniapp") ||
      !command_is(wrapper, "/usr/bin/runDictPen") ||
      !command_is(guardian, "/usr/bin/guardian_run") ||
      !command_is(guardian, "/usr/bin/runDictPen") ||
      !alive(miniapp) || !alive(wrapper) || !alive(guardian) ||
      stopped(wrapper) || stopped(guardian)) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL unrecognized miniapp guardian chain\n");
    return 93;
  }
  const Process firmware_idle = firmware_idle_process();
  const Process weston = weston_process();
  int speaker_volume = read_speaker_volume();
  int lock_fd = open("/tmp/flutter-standalone.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0600);
  if (lock_fd < 0 || flock(lock_fd, LOCK_EX | LOCK_NB)) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL display_lock errno=%d exit=94\n", errno);
    return 94;
  }
  const char* home_path = std::getenv("DENIAL_HOME_DEVICE");
  const char* power_path = std::getenv("DENIAL_POWER_DEVICE");
  int home = home_path ? key_device(home_path, nullptr, KEY_HOME)
                       : key_device(first_present({"/dev/input/by-path/adc-keys",
                                                   "/dev/input/by-path/platform-adc-keys-event"}),
                                    "adc-keys", KEY_HOME);
  int power = power_path ? key_device(power_path, nullptr, KEY_POWER)
                         : key_device(first_present({"/dev/input/by-path/rk805-pwrkey",
                                                     "/dev/input/by-path/platform-ff200000.i2c-platform-rk805-pwrkey-event"}),
                                      "rk805 pwrkey", KEY_POWER);
  const std::string backlight = backlight_path();
  const std::string touch = first_present({"/dev/input/by-path/hyn_ts",
                                           "/dev/input/by-path/platform-ffa00000.i2c-event"});
  const HynitronPanel panel{touch, "/sys/kernel/touchscreen/tp_suspend",
                            "/sys/class/drm/card0-DSI-1/dpms", backlight};
  int brightness = backlight.empty() ? 0 :
      std::atoi(read_file(backlight + "/brightness").c_str());
  if (home < 0 || power < 0 || brightness <= 0 || access((backlight + "/bl_power").c_str(), W_OK)) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL key/backlight profile unavailable\n");
    return 95;
  }
  char session_dir[] = "/tmp/denial-session-XXXXXX";
  if (!mkdtemp(session_dir)) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL session_directory errno=%d exit=96\n", errno);
    return 96;
  }
  const std::string ready = std::string(session_dir) + "/ready";
  const std::string released = std::string(session_dir) + "/released";
  const std::string bluetooth_journal = std::string(session_dir) + "/bluetooth";
  setenv("DENIAL_SESSION_READY", ready.c_str(), 1);
  setenv("DENIAL_SESSION_RELEASED", released.c_str(), 1);
  int recovery_pipe[2];
  if (pipe2(recovery_pipe, O_CLOEXEC)) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL recovery_pipe errno=%d exit=96\n", errno);
    return 96;
  }
  pid_t recovery = fork();
  if (recovery < 0) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL recovery_fork errno=%d exit=96\n", errno);
    return 96;
  }
  if (recovery == 0) {
    close(recovery_pipe[1]);
    close(home);
    close(power);
    recover(recovery_pipe[0], miniapp, wrapper, guardian, firmware_idle, weston, panel, brightness, lock_fd,
            argc > 2 ? argv[2] : "", bluetooth_journal);
  }
  close(recovery_pipe[0]);
  signal(SIGTERM, stop_signal);
  signal(SIGINT, stop_signal);
  signal(SIGPIPE, SIG_IGN);
  int power_pipe[2];
  if (pipe2(power_pipe, O_CLOEXEC | O_NONBLOCK)) {
    std::fprintf(stderr, "DENIAL_SESSION_FATAL power_pipe errno=%d exit=96\n", errno);
    close(recovery_pipe[1]);
    waitpid(recovery, nullptr, 0);
    return 96;
  }
  pid_t runner_pid = fork();
  if (runner_pid == 0) {
    close(power_pipe[1]);
    if (fcntl(power_pipe[0], F_SETFD, 0) < 0) _exit(126);
    // 会话子进程会继续派生 gnome-keyring 等常驻进程；它们若继承了启动器的
    // 锁 fd，就会把 launch.lock 永久占住（表现为"有另一项任务正在进行"）。
    // 只保留传给 runner 的 power fd，其余全部关掉。
    for (int fd = 3; fd < 1024; ++fd) {
      if (fd != power_pipe[0]) close(fd);
    }
    const std::string power_fd = std::to_string(power_pipe[0]);
    setenv("DENIAL_PEN_POWER_FD", power_fd.c_str(), 1);
    setpgid(0, 0);
    signal(SIGTERM, SIG_DFL);
    signal(SIGINT, SIG_DFL);
    unsetenv("DENIAL_PRIVATE_FONT_MOUNTS");
    if (access("/usr/share/fonts", F_OK) < 0 && errno == ENOENT) {
      if (unshare(CLONE_NEWNS) == 0 &&
          mount(nullptr, "/", nullptr, MS_REC | MS_PRIVATE, nullptr) == 0) {
        setenv("DENIAL_PRIVATE_FONT_MOUNTS", "1", 1);
      } else {
        perror("Denial private font namespace");
      }
    }
    execv(argv[1], argv + 1);
    std::fprintf(stderr, "DENIAL_SESSION_FATAL runner_exec errno=%d exit=127\n", errno);
    _exit(127);
  }
  close(power_pipe[0]);
  const char* reason = runner_pid < 0 ? "runner_fork_failed" : "runner_exit";
  if (runner_pid < 0) stopping = 1;
  if (runner_pid > 0) setpgid(runner_pid, runner_pid);
  Process runner = process(runner_pid);
  if (write(recovery_pipe[1], &runner, sizeof(runner)) != sizeof(runner)) {
    reason = "recovery_pipe_failed";
    stopping = 1;
  }
  bool active = false;
  int touch_events = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
  if (touch_events >= 0) {
    for (const auto& path : {panel.dpms, backlight + "/bl_power", backlight + "/actual_brightness"})
      inotify_add_watch(touch_events, path.c_str(), IN_MODIFY | IN_CLOSE_WRITE);
  }
  TouchWakeChecks touch_checks;
  long long deadline = now_ms() + 45000;
  while (!stopping && alive(runner)) {
    if (!active && access(ready.c_str(), F_OK) == 0) {
      reason = "firmware_handoff_failed";
      // The worker inherits a parent-death signal from the Falcon JSAPI. Once
      // recovery is armed, survive the deliberate exit of that exact parent.
      if (prctl(PR_SET_PDEATHSIG, 0) || !alive(miniapp) || stopping ||
          ioctl(home, EVIOCGRAB, 1) || ioctl(power, EVIOCGRAB, 1) ||
          !pause_process(guardian) || !pause_process(wrapper) ||
          (firmware_idle.pid > 1 && !pause_process(firmware_idle)) ||
          (weston.pid > 1 &&
           (send_signal(weston, SIGTERM), !wait_dead(weston, 2000)) &&
           (send_signal(weston, SIGKILL), !wait_dead(weston, 1000))) ||
          !send_signal(miniapp, SIGTERM)) break;
      if (!wait_dead(miniapp, 3000)) {
        send_signal(miniapp, SIGKILL);
        if (!wait_dead(miniapp, 1000)) break;
      }
      if (!touch_file(released)) break;
      active = true;
      reason = "runner_exit";
      touch_checks.note_transition(now_ms());
      std::fprintf(stderr, "DENIAL_SESSION_ACTIVE miniapp=%d guardian=%d runner=%d\n",
                   miniapp.pid, guardian.pid, runner_pid);
      if (firmware_idle.pid > 1)
        std::fprintf(stderr, "DENIAL_FIRMWARE_IDLE paused pid=%d; compositor owns display power\n",
                     firmware_idle.pid);
      if (weston.pid > 1)
        std::fprintf(stderr, "DENIAL_DISPLAY_OWNER stopped pid=%d; compositor owns DRM master\n",
                     weston.pid);
    }
    if (!active && now_ms() > deadline) {
      reason = "startup_timeout";
      break;
    }
    if (active && touch_checks.take_due(now_ms())) panel.resume_touch_if_awake();
    // Input wakes poll immediately. Check child liveness less often after handoff.
    int timeout = active ? 1000 : 100;
    if (active) {
      const long long left = touch_checks.next_ms - now_ms();
      if (left < timeout) timeout = left > 0 ? static_cast<int>(left) : 0;
    }
    struct pollfd inputs[] = {{home, POLLIN, 0}, {power, POLLIN, 0},
                              {touch_events, POLLIN, 0}};
    int count = poll(inputs, 3, timeout);
    if (count < 0 && errno != EINTR) {
      reason = "input_poll_failed";
      break;
    }
    for (auto& input : inputs) {
      if (input.fd == touch_events) {
        alignas(inotify_event) char events[4096];
        if ((input.revents & POLLIN) && read(touch_events, events, sizeof(events)) > 0 && active)
          touch_checks.note_transition(now_ms());
        continue;
      }
      if (!input.revents) continue;
      if (input.revents & (POLLERR | POLLHUP | POLLNVAL)) {
        reason = "input_device_lost";
        stopping = 1;
      }
      struct input_event event;
      while (read(input.fd, &event, sizeof(event)) == sizeof(event)) {
        KeyAction action = session_key_action(event.type, event.code, event.value);
        if (action == KeyAction::Home) {
          std::fprintf(stderr, "DENIAL_SESSION_HOME\n");
          reason = "home_key";
          stopping = 1;
        } else if (active && input.fd == home && event.type == EV_KEY &&
                   (event.code == KEY_VOLUMEUP || event.code == KEY_VOLUMEDOWN) &&
                   event.value == 1) {
          adjust_speaker_volume(argc > 3 ? argv[3] : "", event.code == KEY_VOLUMEUP ? 5 : -5,
                                speaker_volume);
        } else if (active && input.fd == power && event.type == EV_KEY &&
                   event.code == KEY_POWER && (event.value == 0 || event.value == 1)) {
          const unsigned char key = static_cast<unsigned char>(event.value);
          touch_checks.note_transition(now_ms());
          ssize_t sent;
          do {
            sent = write(power_pipe[1], &key, sizeof(key));
          } while (sent < 0 && errno == EINTR);
          if (sent != sizeof(key)) {
            reason = "power_pipe_failed";
            stopping = 1;
          }
        }
      }
    }
  }
  close(power_pipe[1]);
  if (touch_events >= 0) close(touch_events);
  stop_runner(runner);
  int status = 0;
  pid_t waited = -1;
  if (runner_pid > 0) {
    do { waited = waitpid(runner_pid, &status, 0); } while (waited < 0 && errno == EINTR);
    if (waited < 0) std::fprintf(stderr, "DENIAL_SESSION_WAIT_FAILED errno=%d\n", errno);
  }
  if (stop_signal_number) reason = "supervisor_signal";
  const int runner_code = runner_exit_code(waited, status);
  std::fprintf(stderr,
      "DENIAL_SESSION_END reason=%s active=%d runner_exit=%d runner_signal=%d stop_signal=%d elapsed_ms=%lld\n",
      reason, active ? 1 : 0, runner_code,
      waited > 0 && WIFSIGNALED(status) ? WTERMSIG(status) : 0,
      static_cast<int>(stop_signal_number), now_ms() - started);
  close(home);
  close(power);
  close(recovery_pipe[1]);
  while (waitpid(recovery, nullptr, 0) < 0 && errno == EINTR) {}
  unlink(ready.c_str());
  unlink(released.c_str());
  rmdir(session_dir);
  close(lock_fd);
  if (runner_pid < 0) return 97;
  if (stop_signal_number) return 128 + stop_signal_number;
  if (!strcmp(reason, "home_key")) return 0;
  if (strcmp(reason, "runner_exit")) return 98;
  return runner_code;
}
