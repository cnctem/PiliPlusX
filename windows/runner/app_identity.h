#ifndef RUNNER_APP_IDENTITY_H_
#define RUNNER_APP_IDENTITY_H_

#include <windows.h>

// Keep this ID in sync with the shortcuts in packaging/exe/inno_setup.iss.
inline constexpr wchar_t kAppUserModelId[] = L"com.example.piliplusx";
inline constexpr wchar_t kAppDisplayName[] = L"PiliPlusX";

// Call before creating any windows or media sessions. Registers Shell metadata
// and a Start menu shortcut for the current user, including portable builds.
// COM must be initialized. Tests can supply an isolated Programs directory.
HRESULT InitializeAppIdentity(const wchar_t* programs_directory = nullptr);

#endif  // RUNNER_APP_IDENTITY_H_
