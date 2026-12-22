#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>
#include <vector>

#include "flutter_window.h"
#include "netcrux_cli_help.h"
#include "utils.h"

// True when `handle` is a file or a pipe the parent redirected us to.
static bool IsRedirected(HANDLE handle) {
  if (handle == nullptr || handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  const DWORD type = ::GetFileType(handle);
  return type == FILE_TYPE_DISK || type == FILE_TYPE_PIPE;
}

// Writes [text] to standard output. `redirected` is the standard output
// handle as the process received it, read before AttachConsole: when
// cmd is the parent, attaching to its console replaces a redirected handle
// with the console, so `netcrux --help > help.txt` or `| findstr` would get
// nothing (#92). A GUI-subsystem process gets no standard handle when started
// from a console without redirection, so fall back to the attached console.
static int PrintToStdout(HANDLE redirected, const std::string &text) {
  HANDLE out = IsRedirected(redirected) ? redirected
                                        : ::GetStdHandle(STD_OUTPUT_HANDLE);
  bool opened = false;
  if (out == nullptr || out == INVALID_HANDLE_VALUE) {
    out = ::CreateFileW(L"CONOUT$", GENERIC_WRITE, FILE_SHARE_WRITE, nullptr,
                        OPEN_EXISTING, 0, nullptr);
    opened = true;
  }
  if (out == nullptr || out == INVALID_HANDLE_VALUE) {
    // No console and no redirection: nowhere to print.
    return EXIT_SUCCESS;
  }
  DWORD written = 0;
  const BOOL ok = ::WriteFile(out, text.data(), static_cast<DWORD>(text.size()),
                              &written, nullptr);
  if (opened) {
    ::CloseHandle(out);
  }
  return ok ? EXIT_SUCCESS : EXIT_FAILURE;
}

// The `--help` text, through PrintToStdout.
static int PrintHelp(HANDLE redirected) {
  std::string text(kNetCruxHelpText);
  text += "\n";
  return PrintToStdout(redirected, text);
}

// The `--version` line, through PrintToStdout. FLUTTER_VERSION is the version
// the Flutter tool hands CMake (runner/CMakeLists.txt).
static int PrintVersion(HANDLE redirected) {
  return PrintToStdout(redirected, NetCruxVersionLine(FLUTTER_VERSION));
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Read before AttachConsole, which can replace a redirected handle (#92).
  const HANDLE initial_stdout = ::GetStdHandle(STD_OUTPUT_HANDLE);

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // `--help` and `--version` are answered before COM, the window or the
  // Flutter engine exist, so nothing from the renderer reaches stderr. The
  // Dart side keeps its own check for embedders that do not use this runner.
  std::vector<std::string> arguments = GetCommandLineArguments();
  if (NetCruxHelpRequested(arguments)) {
    return PrintHelp(initial_stdout);
  }
  if (NetCruxVersionRequested(arguments)) {
    return PrintVersion(initial_stdout);
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  // The window title is a DISPLAY surface and takes the product name as
  // written, not the lowercase pubspec/target name the Flutter template
  // seeds it with; with the template's name the title bar and taskbar
  // showed "netcrux".
  if (!window.Create(L"NetCrux", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
