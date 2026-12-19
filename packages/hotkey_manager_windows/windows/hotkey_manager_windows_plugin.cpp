#include "hotkey_manager_windows_plugin.h"

// This must be included before many other Windows headers.
#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <sstream>

namespace hotkey_manager_windows {

namespace {

// VideoCompressor fork: hotkey_manager passes the physical key's USB HID usage as
// "keyCode", but RegisterHotKey expects a Windows virtual-key code. Translate
// the usages we support in Dart (letters, digits, numpad, F-keys, navigation)
// to VK codes.
UINT HidUsageToVirtualKey(UINT usage) {
  usage &= 0xFFFF;
  if (usage >= 0x04 && usage <= 0x1D) {
    return 'A' + (usage - 0x04);
  }
  if (usage >= 0x1E && usage <= 0x26) {
    return '1' + (usage - 0x1E);
  }
  if (usage == 0x27) return '0';
  if (usage >= 0x3A && usage <= 0x45) {
    return VK_F1 + (usage - 0x3A);
  }
  if (usage >= 0x59 && usage <= 0x61) {
    return VK_NUMPAD1 + (usage - 0x59);
  }
  switch (usage) {
    case 0x28: return VK_RETURN;
    case 0x29: return VK_ESCAPE;
    case 0x2A: return VK_BACK;
    case 0x2B: return VK_TAB;
    case 0x2C: return VK_SPACE;
    case 0x39: return VK_CAPITAL;
    case 0x46: return VK_SNAPSHOT;
    case 0x47: return VK_SCROLL;
    case 0x48: return VK_PAUSE;
    case 0x49: return VK_INSERT;
    case 0x4A: return VK_HOME;
    case 0x4B: return VK_PRIOR;
    case 0x4C: return VK_DELETE;
    case 0x4D: return VK_END;
    case 0x4E: return VK_NEXT;
    case 0x4F: return VK_RIGHT;
    case 0x50: return VK_LEFT;
    case 0x51: return VK_DOWN;
    case 0x52: return VK_UP;
    case 0x53: return VK_NUMLOCK;
    case 0x54: return VK_DIVIDE;
    case 0x55: return VK_MULTIPLY;
    case 0x56: return VK_SUBTRACT;
    case 0x57: return VK_ADD;
    case 0x58: return VK_RETURN;
    case 0x62: return VK_NUMPAD0;
    case 0x63: return VK_DECIMAL;
    default: return 0;
  }
}

UINT VirtualKeyFromArgs(const flutter::EncodableMap& args) {
  auto key_it = args.find(flutter::EncodableValue("key"));
  if (key_it != args.end()) {
    if (const auto* key_map =
            std::get_if<flutter::EncodableMap>(&key_it->second)) {
      auto usage_it = key_map->find(flutter::EncodableValue("usageCode"));
      if (usage_it != key_map->end()) {
        if (const auto* usage = std::get_if<int32_t>(&usage_it->second)) {
          UINT vk = HidUsageToVirtualKey(static_cast<UINT>(*usage));
          if (vk != 0) return vk;
        }
      }
    }
  }
  // Fallback for callers that already send a Windows virtual-key code.
  auto code_it = args.find(flutter::EncodableValue("keyCode"));
  if (code_it != args.end()) {
    if (const auto* code = std::get_if<int32_t>(&code_it->second)) {
      return HidUsageToVirtualKey(static_cast<UINT>(*code));
    }
  }
  return 0;
}

}  // namespace

// static
void HotkeyManagerWindowsPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          registrar->messenger(), "dev.leanflutter.plugins/hotkey_manager",
          &flutter::StandardMethodCodec::GetInstance());

  auto plugin = std::make_unique<HotkeyManagerWindowsPlugin>(registrar);

  channel->SetMethodCallHandler(
      [plugin_pointer = plugin.get()](const auto& call, auto result) {
        plugin_pointer->HandleMethodCall(call, std::move(result));
      });

  auto event_channel =
      std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
          registrar->messenger(),
          "dev.leanflutter.plugins/hotkey_manager_event",
          &flutter::StandardMethodCodec::GetInstance());
  auto streamHandler = std::make_unique<flutter::StreamHandlerFunctions<>>(
      [plugin_pointer = plugin.get()](
          const flutter::EncodableValue* arguments,
          std::unique_ptr<flutter::EventSink<>>&& events)
          -> std::unique_ptr<flutter::StreamHandlerError<>> {
        return plugin_pointer->OnListen(arguments, std::move(events));
      },
      [plugin_pointer = plugin.get()](const flutter::EncodableValue* arguments)
          -> std::unique_ptr<flutter::StreamHandlerError<>> {
        return plugin_pointer->OnCancel(arguments);
      });
  event_channel->SetStreamHandler(std::move(streamHandler));

  registrar->AddPlugin(std::move(plugin));
}

HotkeyManagerWindowsPlugin::HotkeyManagerWindowsPlugin(
    flutter::PluginRegistrarWindows* registrar) {
  registrar_ = registrar;
  window_proc_id_ = registrar->RegisterTopLevelWindowProcDelegate(
      [this](HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
        return HandleWindowProc(hwnd, message, wparam, lparam);
      });
}

HotkeyManagerWindowsPlugin::~HotkeyManagerWindowsPlugin() {}

std::optional<LRESULT> HotkeyManagerWindowsPlugin::HandleWindowProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam) {
  switch (message) {
    case WM_HOTKEY: {
      int32_t hotkey_id = static_cast<int32_t>(wparam);
      for (const auto& [identifier, id] : hotkey_id_map_) {
        if (id == hotkey_id) {
          flutter::EncodableMap args = flutter::EncodableMap();
          args[flutter::EncodableValue("type")] = "onKeyDown";
          args[flutter::EncodableValue("data")] =
              flutter::EncodableMap({{"identifier", identifier}});
          if (event_sink_) {
            event_sink_->Success(flutter::EncodableValue(args));
          }
          break;
        }
      }
    }
  }
  return std::nullopt;
}

void HotkeyManagerWindowsPlugin::Register(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const flutter::EncodableMap& args =
      std::get<flutter::EncodableMap>(*method_call.arguments());
  UINT virtual_key = VirtualKeyFromArgs(args);
  if (virtual_key == 0) {
    result->Error("unsupported_key",
                  "VideoCompressor: this key is not supported for Windows global hotkeys");
    return;
  }
  std::vector<std::string> modifiers;
  std::string identifier =
      std::get<std::string>(args.at(flutter::EncodableValue("identifier")));
  flutter::EncodableList key_modifier_list = std::get<flutter::EncodableList>(
      args.at(flutter::EncodableValue("modifiers")));
  for (flutter::EncodableValue key_modifier_value : key_modifier_list) {
    std::string key_modifier = std::get<std::string>(key_modifier_value);
    modifiers.push_back(key_modifier);
  }
  int32_t hotkey_id = ++last_registered_hotkey_id_;
  UINT fs_modifiers = GetFsModifiersFromString(modifiers) | MOD_NOREPEAT;
  HWND hwnd = ::GetAncestor(registrar_->GetView()->GetNativeWindow(), GA_ROOT);
  if (!::RegisterHotKey(hwnd, hotkey_id, fs_modifiers, virtual_key)) {
    DWORD error = ::GetLastError();
    std::ostringstream message;
    message << "RegisterHotKey failed for VK " << virtual_key
            << " (WinError " << error << ")";
    result->Error("register_failed", message.str());
    return;
  }
  hotkey_id_map_.insert(std::make_pair(identifier, hotkey_id));
  result->Success(flutter::EncodableValue(true));
}

void HotkeyManagerWindowsPlugin::Unregister(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const flutter::EncodableMap& args =
      std::get<flutter::EncodableMap>(*method_call.arguments());
  std::string identifier =
      std::get<std::string>(args.at(flutter::EncodableValue("identifier")));
  auto it = hotkey_id_map_.find(identifier);
  if (it == hotkey_id_map_.end()) {
    result->Success(flutter::EncodableValue(true));
    return;
  }
  int32_t hotkey_id = it->second;
  ::UnregisterHotKey(
      ::GetAncestor(registrar_->GetView()->GetNativeWindow(), GA_ROOT),
      hotkey_id);
  hotkey_id_map_.erase(identifier);
  result->Success(flutter::EncodableValue(true));
}

void HotkeyManagerWindowsPlugin::UnregisterAll(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  for (auto it = hotkey_id_map_.begin(); it != hotkey_id_map_.end(); ++it) {
    std::string identifier = it->first;
    int32_t hotkey_id = it->second;
    ::UnregisterHotKey(
        ::GetAncestor(registrar_->GetView()->GetNativeWindow(), GA_ROOT),
        hotkey_id);
  }
  hotkey_id_map_.clear();
  result->Success(flutter::EncodableValue(true));
}

UINT HotkeyManagerWindowsPlugin::GetFsModifiersFromString(
    const std::vector<std::string>& modifiers) {
  UINT fs_modifiers = 0x0000;
  for (int32_t i = 0; i < modifiers.size(); i++) {
    UINT fs_modifier = 0x0000;
    if (modifiers[i] == "alt") {
      fs_modifier = MOD_ALT;
    } else if (modifiers[i] == "control") {
      fs_modifier = MOD_CONTROL;
    } else if (modifiers[i] == "meta") {
      fs_modifier = MOD_WIN;
    } else if (modifiers[i] == "shift") {
      fs_modifier = MOD_SHIFT;
    }
    fs_modifiers = fs_modifiers | fs_modifier;
  }
  return fs_modifiers;
}

void HotkeyManagerWindowsPlugin::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& method_call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (method_call.method_name().compare("register") == 0) {
    Register(method_call, std::move(result));
  } else if (method_call.method_name().compare("unregister") == 0) {
    Unregister(method_call, std::move(result));
  } else if (method_call.method_name().compare("unregisterAll") == 0) {
    UnregisterAll(method_call, std::move(result));
  } else {
    result->NotImplemented();
  }
}

std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>>
HotkeyManagerWindowsPlugin::OnListenInternal(
    const flutter::EncodableValue* arguments,
    std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& events) {
  event_sink_ = std::move(events);
  return nullptr;
}

std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>>
HotkeyManagerWindowsPlugin::OnCancelInternal(
    const flutter::EncodableValue* arguments) {
  event_sink_ = nullptr;
  return nullptr;
}

}  // namespace hotkey_manager_windows
