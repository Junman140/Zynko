// Keeps the screens up to date with the engine: reads its snapshot ten
// times a second, collects its events and passes commands on.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'model.dart';
import 'native.dart';

class HubController extends ChangeNotifier {
  HubController(this.engine) {
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) => _poll());
    _poll();
  }

  final HubEngine engine;
  late final Timer _timer;
  HubSnapshot snap = HubSnapshot.empty();

  /// Short notes for the operator (a camera joined, a size changed),
  /// newest first; each fades after a few seconds.
  final List<String> notes = [];

  /// Set when a phone asks to pair, so the screen can open the pairing
  /// window by itself.
  bool pairWaiting = false;

  /// For screenshots of a made-up state: stop reading the engine.
  bool frozen = false;

  void _poll() {
    if (frozen) {
      notifyListeners();
      return;
    }
    final s = engine.state();
    if (s != null) snap = HubSnapshot(s);
    for (final e in engine.events()) {
      switch (e['event']) {
        case 'pair_request':
          pairWaiting = true;
        case 'camera_joined':
          _note('CAM ${e['input']} (${e['name']}) joined.');
        case 'camera_left':
          _note('CAM ${e['input']} (${e['name']}) left.');
        case 'stream_changed':
          _note('CAM ${e['input']} now sends ${e['height']}p so it can keep up.');
        case 'problem':
          _note(e['message'] as String);
      }
    }
    notifyListeners();
  }

  void _note(String n) {
    notes.insert(0, n);
    if (notes.length > 4) notes.removeLast();
    Timer(const Duration(seconds: 6), () {
      notes.remove(n);
      notifyListeners();
    });
  }

  String? send(Map<String, Object?> c) {
    final err = engine.command(c);
    _poll();
    return err;
  }

  void preview(int input) => send({'do': 'preview', 'input': input});
  void cut() => send({'do': 'cut'});
  void auto([int frames = 15]) => send({'do': 'auto', 'frames': frames});
  void fadeToBlack() => send({'do': 'fade_to_black', 'frames': 30});
  void accept(String deviceId) => send({'do': 'accept_phone', 'device_id': deviceId});
  void reject(String deviceId) => send({'do': 'reject_phone', 'device_id': deviceId});
  void zoom(int input, double ratio) => send({'do': 'zoom', 'input': input, 'ratio': ratio});
  void mirror(int input, bool on) => send({'do': 'mirror', 'input': input, 'on': on});
  void talkAll(bool on) => send({'do': 'talk_all', 'on': on});
  void talk(int input, bool on) => send({'do': 'talk', 'input': input, 'on': on});
  void fader(int channel, double db) => send({'do': 'fader', 'channel': channel, 'db': db});
  void mute(int channel, bool on) => send({'do': 'mute', 'channel': channel, 'on': on});
  void preset(String name) => send({'do': 'preset', 'name': name});
  void masterDb(double db) => send({'do': 'master_db', 'db': db});
  void track(int input, {required String follow, int? person, String shot = 'auto', double movement = 0.5}) =>
      send({
        'do': 'track',
        'input': input,
        'set': {'follow': follow, 'person': person, 'shot': shot, 'movement': movement},
      });
  void namePerson(int input, int person, String name) =>
      send({'do': 'name_person', 'input': input, 'person': person, 'name': name});
  void addSource(SourceInfo s) => send({'do': 'add_source', 'kind': s.kind, 'key': s.key});
  void removeInput(int input) => send({'do': 'remove_input', 'input': input});
  void channel(int channel, Map<String, Object?> set) =>
      send({'do': 'channel', 'channel': channel, 'set': set});
  void addSoundcard(String name, {String layout = 'stereo'}) =>
      send({'do': 'add_soundcard', 'name': name, 'layout': layout});
  void removeSoundcard(String name) => send({'do': 'remove_soundcard', 'name': name});
  void channelPreset(int channel, String name) =>
      send({'do': 'channel_preset', 'channel': channel, 'name': name});

  @override
  void dispose() {
    _timer.cancel();
    engine.stop();
    super.dispose();
  }
}
