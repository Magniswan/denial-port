#pragma once
#include <linux/input.h>

enum class KeyAction { None, Home, ToggleScreen };
inline KeyAction session_key_action(unsigned type, unsigned code, int value) {
  // Act on release, once per physical press. Ignore autorepeat and SYN events.
  if (type != EV_KEY || value != 0) return KeyAction::None;
  if (code == KEY_HOME) return KeyAction::Home;
  if (code == KEY_POWER) return KeyAction::ToggleScreen;
  return KeyAction::None;
}
