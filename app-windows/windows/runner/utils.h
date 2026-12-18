#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <windows.h>

#include <string>
#include <vector>

// Toast Activator COM CLSIDs kept distinct between Direct and Store builds so
// both distributions can coexist side-by-side cleanly on the same PC.
// Direct: {D8B5E2A1-4F3C-4A9E-8C2B-1E5D6F7A8B9C}
inline constexpr GUID kClsidBesideDirectToastActivator = {
    0xd8b5e2a1,
    0x4f3c,
    0x4a9e,
    {0x8c, 0x2b, 0x1e, 0x5d, 0x6f, 0x7a, 0x8b, 0x9c}};
inline constexpr const wchar_t kClsidBesideDirectToastActivatorStr[] =
    L"{D8B5E2A1-4F3C-4A9E-8C2B-1E5D6F7A8B9C}";

// Store: {7A4E9C32-6B1D-4E8A-9F25-3C8D1A7E6B40}
inline constexpr GUID kClsidBesideStoreToastActivator = {
    0x7a4e9c32,
    0x6b1d,
    0x4e8a,
    {0x9f, 0x25, 0x3c, 0x8d, 0x1a, 0x7e, 0x6b, 0x40}};
inline constexpr const wchar_t kClsidBesideStoreToastActivatorStr[] =
    L"{7A4E9C32-6B1D-4E8A-9F25-3C8D1A7E6B40}";

// Returns true when running with an MSIX/Store package identity.
bool IsPackaged();

// Returns true when running packaged and activated by Windows via StartupTask
// (which does not pass custom command-line arguments like --minimized).
bool IsPackagedStartupTaskActivation();

// Returns the packaged LocalState directory path when running packaged,
// or an empty string when running unpackaged.
std::wstring GetPackagedLocalStatePath();

// Creates a console for the process, and redirects stdout and stderr to
// it for both the runner and the Flutter library.
void CreateAndAttachConsole();

// Takes a null-terminated wchar_t* encoded in UTF-16 and returns a std::string
// encoded in UTF-8. Returns an empty std::string on failure.
std::string Utf8FromUtf16(const wchar_t* utf16_string);

// Takes a UTF-8 std::string and returns a UTF-16 std::wstring.
std::wstring Utf16FromUtf8(const std::string& utf8_string);

// Gets the command line arguments passed in as a std::vector<std::string>,
// encoded in UTF-8. Returns an empty std::vector<std::string> on failure.
std::vector<std::string> GetCommandLineArguments();

// Sets the current process working directory to the directory containing the
// executable so relative asset paths resolve when launched from Run / Explorer.
void SetWorkingDirectoryToExecutableDir();

// Returns the current user's SID string (e.g., "S-1-5-21-...").
std::wstring GetCurrentUserSidString();

// Returns the per-user mutex name for single-instance enforcement.
std::wstring GetSingleInstanceMutexName();

// Returns the per-user named pipe path for local IPC.
std::wstring GetLocalIpcPipeName();

// Sends the command line arguments (or "--show" if empty) to the running
// primary instance over the per-user named pipe. Returns true on success.
bool SendArgsToRunningInstance(const std::vector<std::string>& args);

#endif  // RUNNER_UTILS_H_
