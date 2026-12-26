#include "flutter_window.h"

#include <commdlg.h>
#include <shlobj.h>
#include <wincrypt.h>

#include <filesystem>
#include <fstream>
#include <optional>
#include <string>
#include <vector>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return L"";
  int len = MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, nullptr, 0);
  if (len <= 0) return L"";
  std::wstring out(len - 1, L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.c_str(), -1, &out[0], len);
  return out;
}

std::string WideToUtf8(const std::wstring& w) {
  if (w.empty()) return "";
  int len = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, nullptr, 0, nullptr, nullptr);
  if (len <= 0) return "";
  std::string out(len - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.c_str(), -1, &out[0], len, nullptr, nullptr);
  return out;
}

std::wstring SanitizeKey(const std::string& key) {
  std::wstring out;
  for (unsigned char c : key) {
    if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
        (c >= '0' && c <= '9') || c == '_' || c == '-') {
      out.push_back(static_cast<wchar_t>(c));
    }
  }
  return out.empty() ? L"default" : out;
}

std::filesystem::path SecureBlobPath(const std::string& key) {
  PWSTR raw = nullptr;
  std::filesystem::path base;
  if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &raw)) && raw) {
    base = std::filesystem::path(raw) / L"com.easyledger" / L"Easy Ledger" / L"secure";
    CoTaskMemFree(raw);
  } else {
    base = std::filesystem::temp_directory_path() / L"EasyLedgerSecure";
  }
  std::error_code ec;
  std::filesystem::create_directories(base, ec);
  return base / (SanitizeKey(key) + L".dpapi");
}

bool SecureWriteDpapi(const std::string& key, const std::string& value) {
  DATA_BLOB in_blob;
  in_blob.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(value.data()));
  in_blob.cbData = static_cast<DWORD>(value.size());
  DATA_BLOB out_blob = {0, nullptr};
  if (!CryptProtectData(&in_blob, L"EasyLedgerCredential", nullptr, nullptr,
                        nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out_blob)) {
    return false;
  }
  auto path = SecureBlobPath(key);
  std::ofstream file(path, std::ios::binary | std::ios::trunc);
  bool ok = false;
  if (file.is_open()) {
    file.write(reinterpret_cast<const char*>(out_blob.pbData), out_blob.cbData);
    ok = file.good();
  }
  LocalFree(out_blob.pbData);
  return ok;
}

std::optional<std::string> SecureReadDpapi(const std::string& key) {
  auto path = SecureBlobPath(key);
  std::ifstream file(path, std::ios::binary);
  if (!file.is_open()) return std::nullopt;
  std::vector<char> bytes((std::istreambuf_iterator<char>(file)),
                          std::istreambuf_iterator<char>());
  if (bytes.empty()) return std::nullopt;
  DATA_BLOB in_blob;
  in_blob.pbData = reinterpret_cast<BYTE*>(bytes.data());
  in_blob.cbData = static_cast<DWORD>(bytes.size());
  DATA_BLOB out_blob = {0, nullptr};
  if (!CryptUnprotectData(&in_blob, nullptr, nullptr, nullptr, nullptr,
                          CRYPTPROTECT_UI_FORBIDDEN, &out_blob)) {
    return std::nullopt;
  }
  std::string plain(reinterpret_cast<const char*>(out_blob.pbData), out_blob.cbData);
  SecureZeroMemory(out_blob.pbData, out_blob.cbData);
  LocalFree(out_blob.pbData);
  return plain;
}

void SecureDeleteDpapi(const std::string& key) {
  std::error_code ec;
  std::filesystem::remove(SecureBlobPath(key), ec);
}

std::wstring BuildFilter(const std::vector<std::string>& exts) {
  std::wstring filter;
  if (!exts.empty()) {
    std::wstring patterns;
    for (size_t i = 0; i < exts.size(); ++i) {
      if (i > 0) patterns += L";";
      patterns += L"*." + Utf8ToWide(exts[i]);
    }
    filter += L"Supported Files (" + patterns + L")";
    filter.push_back(L'\0');
    filter += patterns;
    filter.push_back(L'\0');
  }
  filter += L"All Files (*.*)";
  filter.push_back(L'\0');
  filter += L"*.*";
  filter.push_back(L'\0');
  filter.push_back(L'\0');
  return filter;
}

std::optional<std::string> ShowOpenDialog(HWND owner,
                                          const std::string& title,
                                          const std::vector<std::string>& exts) {
  wchar_t file_buf[4096] = {0};
  std::wstring wtitle = Utf8ToWide(title);
  std::wstring filter = BuildFilter(exts);
  OPENFILENAMEW ofn = {};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = owner;
  ofn.lpstrFilter = filter.c_str();
  ofn.lpstrFile = file_buf;
  ofn.nMaxFile = sizeof(file_buf) / sizeof(wchar_t);
  ofn.lpstrTitle = wtitle.c_str();
  ofn.Flags = OFN_PATHMUSTEXIST | OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR;
  if (GetOpenFileNameW(&ofn)) {
    return WideToUtf8(file_buf);
  }
  return std::nullopt;
}

std::optional<std::string> ShowSaveDialog(HWND owner,
                                          const std::string& title,
                                          const std::string& suggested,
                                          const std::string& ext) {
  wchar_t file_buf[4096] = {0};
  std::wstring wsuggest = Utf8ToWide(suggested);
  wcsncpy_s(file_buf, wsuggest.c_str(), _TRUNCATE);
  std::wstring wtitle = Utf8ToWide(title);
  std::wstring wext = Utf8ToWide(ext);
  std::vector<std::string> exts;
  if (!ext.empty()) exts.push_back(ext);
  std::wstring filter = BuildFilter(exts);
  OPENFILENAMEW ofn = {};
  ofn.lStructSize = sizeof(ofn);
  ofn.hwndOwner = owner;
  ofn.lpstrFilter = filter.c_str();
  ofn.lpstrFile = file_buf;
  ofn.nMaxFile = sizeof(file_buf) / sizeof(wchar_t);
  ofn.lpstrTitle = wtitle.c_str();
  ofn.lpstrDefExt = wext.empty() ? nullptr : wext.c_str();
  ofn.Flags = OFN_PATHMUSTEXIST | OFN_OVERWRITEPROMPT | OFN_NOCHANGEDIR;
  if (GetSaveFileNameW(&ofn)) {
    return WideToUtf8(file_buf);
  }
  return std::nullopt;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // Register Easy Ledger native OS bridge (Win32 DPAPI + native File Dialogs).
  auto channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "com.easyledger/platform",
      &flutter::StandardMethodCodec::GetInstance());
  HWND hwnd = GetHandle();
  channel->SetMethodCallHandler(
      [hwnd](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const auto& method = call.method_name();
        const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

        auto get_str = [args](const char* k) -> std::string {
          if (!args) return "";
          auto it = args->find(flutter::EncodableValue(k));
          if (it == args->end()) return "";
          if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
          return "";
        };

        if (method == "isSecureStorageAvailable") {
          result->Success(flutter::EncodableValue(true));
        } else if (method == "secureRead") {
          auto val = SecureReadDpapi(get_str("key"));
          if (val.has_value()) {
            result->Success(flutter::EncodableValue(*val));
          } else {
            result->Success();
          }
        } else if (method == "secureWrite") {
          bool ok = SecureWriteDpapi(get_str("key"), get_str("value"));
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "secureDelete") {
          SecureDeleteDpapi(get_str("key"));
          result->Success();
        } else if (method == "pickOpenFile") {
          std::vector<std::string> exts;
          if (args) {
            auto it = args->find(flutter::EncodableValue("extensions"));
            if (it != args->end()) {
              if (const auto* list = std::get_if<flutter::EncodableList>(&it->second)) {
                for (const auto& item : *list) {
                  if (const auto* s = std::get_if<std::string>(&item)) {
                    exts.push_back(*s);
                  }
                }
              }
            }
          }
          auto picked = ShowOpenDialog(hwnd, get_str("title"), exts);
          if (picked.has_value()) {
            result->Success(flutter::EncodableValue(*picked));
          } else {
            result->Success();
          }
        } else if (method == "pickSaveFile") {
          auto picked = ShowSaveDialog(hwnd, get_str("title"),
                                       get_str("suggestedName"),
                                       get_str("extension"));
          if (picked.has_value()) {
            result->Success(flutter::EncodableValue(*picked));
          } else {
            result->Success();
          }
        } else {
          result->NotImplemented();
        }
      });
  platform_channel_ = std::move(channel);

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  platform_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
