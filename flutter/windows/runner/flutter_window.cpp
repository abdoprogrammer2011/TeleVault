#include "flutter_window.h"
#include <optional>
#include <exception>
#include "generated_plugin_registrant.h"
#include <filesystem>
#include <fstream>

namespace {
void LogFlutterWindow(const char* message) {
  try {
    wchar_t tempPath[MAX_PATH]{};
    if (::GetTempPathW(MAX_PATH, tempPath) == 0) return;
    std::ofstream log(std::filesystem::path(tempPath) / "televault-startup.log", std::ios::app);
    if (log) log << message << '\n';
  } catch (...) {
  }
}
}

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  try {
    LogFlutterWindow("before_flutter_view_controller");
    const RECT frame = GetClientArea();
    flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
        frame.right - frame.left, frame.bottom - frame.top, project_);
    if (!flutter_controller_) {
      OutputDebugStringA("TeleVault: FlutterViewController allocation failed");
      return false;
    }
    auto* engine = flutter_controller_->engine();
    if (!engine) {
      LogFlutterWindow("flutter_engine_unavailable");
      OutputDebugStringA("TeleVault: Flutter engine unavailable");
      return false;
    }
    auto* native_view = flutter_controller_->view();
    if (!native_view) {
      LogFlutterWindow("flutter_native_view_unavailable");
      OutputDebugStringA("TeleVault: Flutter native view unavailable");
      return false;
    }
    LogFlutterWindow("before_plugin_registration");
    RegisterPlugins(engine);
    LogFlutterWindow("after_plugin_registration");
    const HWND view_window = native_view->GetNativeWindow();
    if (!view_window) {
      LogFlutterWindow("flutter_native_window_unavailable");
      return false;
    }
    LogFlutterWindow("before_native_view_attach");
    SetChildContent(view_window);
    LogFlutterWindow("after_native_view_attach");
    engine->SetNextFrameCallback([this]() { Show(); });
    flutter_controller_->ForceRedraw();
  } catch (const std::exception& error) {
    LogFlutterWindow(error.what());
    OutputDebugStringA(error.what());
    flutter_controller_.reset();
    return false;
  } catch (...) {
    LogFlutterWindow("unknown_flutter_window_failure");
    OutputDebugStringA("TeleVault: unknown Flutter startup failure");
    flutter_controller_.reset();
    return false;
  }
  return true;
}

void FlutterWindow::OnDestroy() {
  flutter_controller_.reset();
  Win32Window::OnDestroy();
}

LRESULT FlutterWindow::MessageHandler(HWND window, UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(window, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
    if (message == WM_FONTCHANGE && flutter_controller_->engine()) {
      flutter_controller_->engine()->ReloadSystemFonts();
    }
  }
  return Win32Window::MessageHandler(window, message, wparam, lparam);
}
