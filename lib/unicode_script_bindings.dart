import 'dart:typed_data';

import 'package:javelin_steno_script/src/byte_code_builder.dart';
import 'package:javelin_steno_script/src/module.dart';

import 'src/functions.dart';

class UnicodeScriptBindings {
  static const functions = <InBuiltScriptFunction>[
    InBuiltScriptFunction('pressKey', 1, ReturnType.none, 0),
    InBuiltScriptFunction('releaseKey', 1, ReturnType.none, 1),
    InBuiltScriptFunction('tapKey', 1, ReturnType.none, 2),
    InBuiltScriptFunction('emitKeyCode', 1, ReturnType.none, 3),
    InBuiltScriptFunction('flush', 0, ReturnType.none, 4),
    InBuiltScriptFunction('getLedStatus', 1, ReturnType.boolean, 5),
    InBuiltScriptFunction('releaseModifiers', 0, ReturnType.none, 6),
    InBuiltScriptFunction('sleep', 1, ReturnType.none, 7),
  ];

  static const constants = '''
const SC_NONE = 0;
const SC_A = 0x04;
const SC_B = 0x05;
const SC_C = 0x06;
const SC_D = 0x07;
const SC_E = 0x08;
const SC_F = 0x09;
const SC_G = 0x0a;
const SC_H = 0x0b;
const SC_I = 0x0c;
const SC_J = 0x0d;
const SC_K = 0x0e;
const SC_L = 0x0f;
const SC_M = 0x10;
const SC_N = 0x11;
const SC_O = 0x12;
const SC_P = 0x13;
const SC_Q = 0x14;
const SC_R = 0x15;
const SC_S = 0x16;
const SC_T = 0x17;
const SC_U = 0x18;
const SC_V = 0x19;
const SC_W = 0x1a;
const SC_X = 0x1b;
const SC_Y = 0x1c;
const SC_Z = 0x1d;
const SC_1 = 0x1e;
const SC_2 = 0x1f;
const SC_3 = 0x20;
const SC_4 = 0x21;
const SC_5 = 0x22;
const SC_6 = 0x23;
const SC_7 = 0x24;
const SC_8 = 0x25;
const SC_9 = 0x26;
const SC_0 = 0x27;
const SC_ENTER = 0x28;
const SC_ESC = 0x29;
const SC_BACKSPACE = 0x2a;
const SC_TAB = 0x2b;
const SC_SPACE = 0x2c;
const SC_MINUS = 0x2d;
const SC_EQUAL = 0x2e;
const SC_L_BRACKET = 0x2f;
const SC_R_BRACKET = 0x30;
const SC_BACKSLASH = 0x31;
const SC_HASH_TILDE = 0x32;
const SC_SEMICOLON = 0x33;
const SC_APOSTROPHE = 0x34;
const SC_GRAVE = 0x35;
const SC_COMMA = 0x36;
const SC_DOT = 0x37;
const SC_SLASH = 0x38;
const SC_CAPS = 0x39;
const SC_F1 = 0x3a;
const SC_F2 = 0x3b;
const SC_F3 = 0x3c;
const SC_F4 = 0x3d;
const SC_F5 = 0x3e;
const SC_F6 = 0x3f;
const SC_F7 = 0x40;
const SC_F8 = 0x41;
const SC_F9 = 0x42;
const SC_F10 = 0x43;
const SC_F11 = 0x44;
const SC_F12 = 0x45;
const SC_SYS_RQ = 0x46;
const SC_SCROLL_LOCK = 0x47;
const SC_PAUSE = 0x48;
const SC_INSERT = 0x49;
const SC_HOME = 0x4a;
const SC_PAGE_UP = 0x4b;
const SC_DELETE = 0x4c;
const SC_END = 0x4d;
const SC_PAGE_DOWN = 0x4e;
const SC_RIGHT = 0x4f;
const SC_LEFT = 0x50;
const SC_DOWN = 0x51;
const SC_UP = 0x52;
const SC_NUM_LOCK = 0x53;
const SC_KP_SLASH = 0x54;
const SC_KP_ASTERISK = 0x55;
const SC_KP_MINUS = 0x56;
const SC_KP_PLUS = 0x57;
const SC_KP_ENTER = 0x58;
const SC_KP_1 = 0x59;
const SC_KP_2 = 0x5a;
const SC_KP_3 = 0x5b;
const SC_KP_4 = 0x5c;
const SC_KP_5 = 0x5d;
const SC_KP_6 = 0x5e;
const SC_KP_7 = 0x5f;
const SC_KP_8 = 0x60;
const SC_KP_9 = 0x61;
const SC_KP_0 = 0x62;
const SC_KP_DOT = 0x63;
const SC_BACKSLASH_PIPE = 0x64;
const SC_COMPOSE = 0x65;
const SC_POWER = 0x66;
const SC_KP_EQUAL = 0x67;
const SC_F13 = 0x68;
const SC_F14 = 0x69;
const SC_F15 = 0x6a;
const SC_F16 = 0x6b;
const SC_F17 = 0x6c;
const SC_F18 = 0x6d;
const SC_F19 = 0x6e;
const SC_F20 = 0x6f;
const SC_F21 = 0x70;
const SC_F22 = 0x71;
const SC_F23 = 0x72;
const SC_F24 = 0x73;
const SC_OPEN = 0x74;
const SC_HELP = 0x75;
const SC_MENU = 0x76;
const SC_SELECT = 0x77;
const SC_STOP = 0x78;
const SC_AGAIN = 0x79;
const SC_UNDO = 0x7a;
const SC_CUT = 0x7b;
const SC_COPY = 0x7c;
const SC_PASTE = 0x7d;
const SC_FIND = 0x7e;
const SC_MUTE = 0x7f;
const SC_VOLUME_UP = 0x80;
const SC_VOLUME_DOWN = 0x81;
const SC_KP_COMMA = 0x85;
const SC_L_CTRL = 0xe0;
const SC_L_SHIFT = 0xe1;
const SC_L_ALT = 0xe2;
const SC_L_META = 0xe3;
const SC_R_CTRL = 0xe4;
const SC_R_SHIFT = 0xe5;
const SC_R_ALT = 0xe6;
const SC_R_META = 0xe7;
const SC_CONSUMER_PLAY = 0xa0;
const SC_CONSUMER_PAUSE = 0xa1;
const SC_CONSUMER_RECORD = 0xa2;
const SC_CONSUMER_FAST_FORWARD = 0xa3;
const SC_CONSUMER_REWIND = 0xa4;
const SC_CONSUMER_SCAN_NEXT_TRACK = 0xa5;
const SC_CONSUMER_SCAN_PREVIOUS_TRACK = 0xa6;
const SC_CONSUMER_STOP = 0xa7;
const SC_CONSUMER_EJECT = 0xa8;
const SC_CONSUMER_STOP_EJECT = 0xbc;
const SC_CONSUMER_PLAY_PAUSE = 0xbd;
const SC_CONSUMER_PLAY_SKIP = 0xbe;
const SC_CONSUMER_MUTE = 0xd2;
const SC_CONSUMER_VOLUME_UP = 0xd9;
const SC_CONSUMER_VOLUME_DOWN = 0xda;
const SC_CONSUMER_BRIGHTNESS_UP = 0xde;
const SC_CONSUMER_BRIGHTNESS_DOWN = 0xdf;
const LED_STATUS_NUM_LOCK = 0;
const LED_STATUS_CAPS_LOCK = 1;
const LED_STATUS_SCROLL_LOCK = 2;
const LED_STATUS_COMPOSE = 3;
const LED_STATUS_KANA = 4;
const MODIFIER_L_CTRL = 0x100;
const MODIFIER_L_SHIFT = 0x200;
const MODIFIER_L_ALT = 0x400;
const MODIFIER_L_META = 0x800;
const MODIFIER_R_CTRL = 0x1000;
const MODIFIER_R_SHIFT = 0x2000;
const MODIFIER_R_ALT = 0x4000;
const MODIFIER_R_META = 0x8000;
''';

  static List<String> createRootFunctionList() {
    return const [
      'init', //
      'begin',
      'emit',
      'end',
    ];
  }
}

extension UnicodeScriptModule on ScriptModule {
  Uint8List createByteCode({required int scriptByteCodeVersion}) =>
      ScriptByteCodeBuilder(
        module: this,
        byteCodeVersion: scriptByteCodeVersion,
        requiredFunctions: UnicodeScriptBindings.createRootFunctionList(),
      ).createByteCode();
}
