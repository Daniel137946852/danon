#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <shobjidl.h>
#include <windows.h>

#include <cwchar>
#include <string>

#include "flutter_window.h"
#include "utils.h"
#include "window_frame.h"

namespace {

// FORK CHANGE: own identity (upstream: "0xTangerine.YesPlayMusic") so the taskbar,
// notifications and media controls never mix with an installed YesPlayMusic.
// Keep in sync with notifications.cpp.
constexpr wchar_t kAppUserModelId[] = L"Daniel137946852.Danon";
constexpr wchar_t kAppDisplayName[] = L"Danon";

std::wstring ExecutableDir() {
  std::wstring path(MAX_PATH, L'\0');
  for (;;) {
    const DWORD len =
        ::GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
    if (len == 0) return {};
    if (len < path.size()) {
      path.resize(len);
      break;
    }
    if (path.size() >= 32768) return {};
    path.resize(path.size() * 2);
  }
  const size_t slash = path.find_last_of(L"\\/");
  return slash == std::wstring::npos ? std::wstring{} : path.substr(0, slash);
}

void WriteRegString(HKEY key, const wchar_t* name, const std::wstring& value) {
  const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  ::RegSetValueExW(key, name, 0, REG_SZ,
                   reinterpret_cast<const BYTE*>(value.c_str()), bytes);
}

// Gives unpackaged Win32 launches a stable AUMID so Windows 11 SMTC resolves
// the app name and icon instead of showing "Unknown app".
void RegisterAppIdentity() {
  ::SetCurrentProcessExplicitAppUserModelID(kAppUserModelId);
  const std::wstring subkey =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAppUserModelId;
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, nullptr,
                        REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return;
  }
  WriteRegString(key, L"DisplayName", kAppDisplayName);
  const std::wstring dir = ExecutableDir();
  if (!dir.empty()) {
    const std::wstring icon_png =
        dir + L"\\data\\flutter_assets\\assets\\app_icon.png";
    if (::GetFileAttributesW(icon_png.c_str()) != INVALID_FILE_ATTRIBUTES) {
      WriteRegString(key, L"IconUri", icon_png);
    }
  }
  ::RegCloseKey(key);
}

std::wstring ExecutablePath() {
  std::wstring path(32768, L'\0');
  const DWORD len = ::GetModuleFileNameW(nullptr, path.data(),
                                         static_cast<DWORD>(path.size()));
  if (len == 0 || len >= path.size()) return {};
  path.resize(len);
  return path;
}

// Whether a graphics processor was picked for this program in Windows
// (Settings > System > Display > Graphics).
bool GpuChosenInWindowsSettings() {
  const std::wstring exe = ExecutablePath();
  if (exe.empty()) return false;
  wchar_t value[1024] = {};
  DWORD bytes = sizeof(value) - sizeof(wchar_t);
  if (::RegGetValueW(HKEY_CURRENT_USER,
                     L"Software\\Microsoft\\DirectX\\UserGpuPreferences",
                     exe.c_str(), RRF_RT_REG_SZ, nullptr, value,
                     &bytes) != ERROR_SUCCESS) {
    return false;
  }
  return std::wcsstr(value, L"GpuPreference=1") != nullptr ||
         std::wcsstr(value, L"GpuPreference=2") != nullptr;
}

std::wstring EnvironmentValue(const wchar_t* name) {
  wchar_t value[32] = {};
  const DWORD len = ::GetEnvironmentVariableW(name, value, 32);
  return len > 0 && len < 32 ? std::wstring(value, len) : std::wstring{};
}

// FORK CHANGE: draw with the power saving (integrated) graphics processor. A
// music player gains nothing from the powerful one, which on a laptop with both
// had to load its driver and give up graphics memory games could use. A choice
// made for Danon in Windows' graphics settings is left to Windows.
void ChooseGraphics(flutter::DartProject& project) {
  // TRIAL BUILD ONLY: measured one against the other, then removed.
  const std::wstring gpu = EnvironmentValue(L"DANON_TRIAL_GPU");
  if (EnvironmentValue(L"DANON_TRIAL_RENDERER") == L"skia") {
    project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
  }
  if (gpu == L"default") return;
  if (gpu == L"high") {
    project.set_gpu_preference(flutter::GpuPreference::HighPerformancePreference);
    return;
  }
  if (GpuChosenInWindowsSettings()) return;
  project.set_gpu_preference(flutter::GpuPreference::LowPowerPreference);
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  RegisterAppIdentity();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  ChooseGraphics(project);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // 界面按 1440 × 900 设计，最小尺寸见 FlutterWindow::MessageHandler。
  // Opens where it was last time, fitted to the monitors there are now
  // (window_frame.h); the window stays hidden until Flutter's first frame.
  if (!window.Create(L"Danon", InitialWindowFrame())) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }
  // The loop can also end with the window still open (an app-wide quit);
  // WM_DESTROY then arrives from ~Win32Window, past FlutterWindow's handler.
  SaveWindowFrame(window.GetHandle());
  // FORK CHANGE: close the window here, as the tray's Quit does. After an app-wide quit
  // ("Update now", "Quit Danon") it was left to the destructor, which tears the engine down
  // after CoUninitialize: the program crashed in flutter_windows.dll as it left.
  window.Destroy();

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
