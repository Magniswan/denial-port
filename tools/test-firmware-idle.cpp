// On-device test of the firmware daemon and the production recovery function.
// Its accelerated policy is bind-mounted only inside a private namespace.
#define main display_session_main
#include "../amr/display-session.cpp"
#undef main
#include <cassert>

int main() {
  assert(unshare(CLONE_NEWNS) == 0);
  assert(mount(nullptr, "/", nullptr, MS_REC | MS_PRIVATE, nullptr) == 0);
  char folder[] = "/tmp/denial-idle-test-XXXXXX";
  assert(mkdtemp(folder));
  const std::string base = folder;
  const std::string expired = base + "/expired";
  const std::string config = base + "/config";
  {
    std::ofstream out(config);
    out << "[Global]\nlisten = /dev/input/by-path/fake-keys\n[Idle]\n"
           "3s = echo expired >> " << expired << "\n";
    assert(out.good());
  }
  assert(mount(config.c_str(), "/etc/input-event-daemon.conf", nullptr, MS_BIND, nullptr) == 0);
  pid_t child = fork();
  assert(child >= 0);
  if (child == 0) {
    prctl(PR_SET_PDEATHSIG, SIGKILL);
    execl("/usr/bin/input-event-daemon", "input-event-daemon", "-D", "-v", static_cast<char*>(nullptr));
    _exit(127);
  }
  sleep(1);
  const Process idle = process(child);
  assert(pause_process(idle));
  sleep(5);
  assert(access(expired.c_str(), F_OK) != 0);
  restore_firmware_idle(idle);
  sleep(1);
  assert(alive(idle) && !stopped(idle));
  assert(access(expired.c_str(), F_OK) != 0);
  for (int attempt = 0; attempt < 80 && access(expired.c_str(), F_OK) != 0; ++attempt)
    usleep(100000);
  assert(access(expired.c_str(), F_OK) == 0);
  send_signal(idle, SIGTERM);
  int status = 0;
  assert(waitpid(child, &status, 0) == child);
  assert(umount("/etc/input-event-daemon.conf") == 0);
  unlink(config.c_str());
  unlink(expired.c_str());
  rmdir(folder);
  std::puts("Firmware idle pause/reload/resume passed");
}
