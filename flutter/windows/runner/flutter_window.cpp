#include "flutter_window.h"
#include <optional>
#include <exception>
#include "generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) return false;
  try {
    flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
        frame.right - frame.left, frame.bottom - frame.top, project_);
    if (!flutter_controller_) {
      OutputDebugStringA("TeleVault: FlutterViewController allocation failed");
      return false;
    }
    auto* engine = flutter_controller_->engine();
    if (!engine) {
      OutputDebugStringA("TeleVault: Flutter engine unavailable");
      return false;
    }
    RegisterPlugins(engine);
    auto* native_view = flutter_controller_->view();
    if (!native_view) {
      OutputDebugStringA("TeleVault: Flutter native view unavailable");
      return false;
    }
    SetChildContent(native_view->GetNativeWindow());
  } catch (const std::exception& error) {
    OutputDebugStringA(error.what());
    flutter_controller_.reset();
    return false;
  } catch (...) {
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
