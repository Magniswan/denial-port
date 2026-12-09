// Run in an empty temporary directory passed as argv[1]. Time is simulated.
#define main display_session_main
#include "../amr/display-session.cpp"
#undef main
#include <cassert>

int main(int argc, char** argv) {
  assert(runner_exit_code(-1, 0) == 98);
  assert(runner_exit_code(12, 23 << 8) == 23);
  assert(runner_exit_code(12, SIGSEGV) == 128 + SIGSEGV);
  stop_signal(SIGTERM);
  assert(stopping && stop_signal_number == SIGTERM);
  stopping = stop_signal_number = 0;
  assert(argc == 2 && chdir(argv[1]) == 0);
  const HynitronPanel panel{"hyn_ts", "tp_suspend", "dpms", "."};
  for (const char* path : {"hyn_ts", "tp_suspend", "dpms", "bl_power", "actual_brightness"})
    assert(touch_file(path));
  auto put = [](const char* path, const char* value) {
    std::ofstream out(path);
    out << value;
    assert(out.good());
  };
  put("tp_suspend", "1\n");
  put("dpms", "Off\n");
  put("bl_power", "4\n");
  put("actual_brightness", "0\n");

  TouchWakeChecks checks;
  auto tick = [&](int now) {
    if (checks.take_due(now)) panel.resume_touch_if_awake();
  };
  // Half an hour blanked. Wake has no further events after the key release.
  const int wake = 30 * 60 * 1000;
  for (int now = 0; now < wake; now += 1000) tick(now);
  checks.note_transition(wake);
  checks.note_transition(wake + 50);
  for (int elapsed = 100; elapsed <= 2200; elapsed += 50) {
    if (elapsed == 900) put("dpms", "On\n");
    if (elapsed == 1300) put("bl_power", "0\n");
    if (elapsed == 2000) put("actual_brightness", "80\n");
    tick(wake + elapsed);
    if (elapsed < 2000) assert(read_file("tp_suspend") == "1\n");
  }
  assert(read_file("tp_suspend") == "0\n");

  // A late driver suspend (or a missed inotify event) after the fast checks.
  for (int elapsed = 2250; elapsed <= 6000; elapsed += 50) tick(wake + elapsed);
  put("tp_suspend", "1\n");
  for (int elapsed = 6050; elapsed <= 12000; elapsed += 50) tick(wake + elapsed);
  assert(read_file("tp_suspend") == "0\n");

  // A second power toggle blanks the panel while the fast checks are pending.
  put("dpms", "Off\n");
  put("tp_suspend", "1\n");
  checks.note_transition(wake + 12000);
  for (int elapsed = 12050; elapsed <= 18000; elapsed += 50) {
    tick(wake + elapsed);
    checks.note_transition(wake + elapsed);
  }
  assert(read_file("tp_suspend") == "1\n");
  put("dpms", "On\n");
  // Repeated notifications cannot postpone an already scheduled check.
  for (int elapsed = 18050; elapsed <= 18200; elapsed += 50) {
    tick(wake + elapsed);
    checks.note_transition(wake + elapsed);
  }
  assert(read_file("tp_suspend") == "0\n");

  put("tp_suspend", "1\n");
  put("bl_power", "4\n");
  panel.resume_touch_if_awake();
  assert(read_file("tp_suspend") == "1\n");
  put("bl_power", "0\n");
  assert(unlink("hyn_ts") == 0);
  panel.resume_touch_if_awake();
  assert(read_file("tp_suspend") == "1\n");
}
