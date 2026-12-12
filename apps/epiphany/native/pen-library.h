/* SPDX-License-Identifier: GPL-3.0-or-later */
#pragma once
#include <flutter_linux/flutter_linux.h>
#include <webkit2/webkit2.h>

void pen_library_state (FlValue *state, WebKitWebView *page);
void pen_library_call (FlMethodCall *call, WebKitWebView *page);
