// What the engine reports, read from its JSON snapshot.

class PersonInfo {
  PersonInfo(Map<String, dynamic> j)
      : id = j['id'] as int,
        label = (j['label'] as String?) ?? '',
        x = ((j['x'] as num?) ?? 0).toDouble(),
        y = ((j['y'] as num?) ?? 0).toDouble(),
        w = ((j['w'] as num?) ?? 0).toDouble(),
        h = ((j['h'] as num?) ?? 0).toDouble(),
        followed = (j['followed'] as bool?) ?? false,
        holding = (j['holding'] as bool?) ?? false;
  final int id;
  final String label;
  final double x, y, w, h;
  final bool followed;
  final bool holding;
  String get name => label.isEmpty ? 'Person $id' : label;
}

class TrackInfo {
  TrackInfo(Map<String, dynamic> j)
      : follow = ((j['settings'] as Map?)?['follow'] as String?) ?? 'off',
        person = (j['settings'] as Map?)?['person'] as int?,
        shot = ((j['settings'] as Map?)?['shot'] as String?) ?? 'auto',
        movement = (((j['settings'] as Map?)?['movement'] as num?) ?? 0.5).toDouble(),
        people = ((j['people'] as List?) ?? []).map((e) => PersonInfo(e as Map<String, dynamic>)).toList(),
        frame = ((j['frame'] as List?) ?? [0, 0, 1, 1]).map((e) => (e as num).toDouble()).toList(),
        status = (j['status'] as String?) ?? '',
        rate = ((j['rate'] as num?) ?? 0).toDouble();
  final String follow;
  final int? person;
  final String shot;
  final double movement;
  final List<PersonInfo> people;
  final List<double> frame;
  final String status;
  final double rate;
}

class InputInfo {
  InputInfo(Map<String, dynamic> j)
      : id = j['id'] as int,
        name = (j['name'] as String?) ?? '',
        kind = (j['kind'] as String?) ?? 'phone',
        connected = (j['connected'] as bool?) ?? false,
        live = (j['live'] as bool?) ?? false,
        next = (j['next'] as bool?) ?? false,
        fps = ((j['fps'] as num?) ?? 0).toDouble(),
        height = (j['height'] as int?) ?? 0,
        soundPercent = ((j['sound_percent'] as num?) ?? 0).toDouble(),
        battery = j['battery_percent'] as int?,
        temperature = (j['temperature_c'] as num?)?.toDouble(),
        zoom = ((j['zoom'] as num?) ?? 1).toDouble(),
        zoomMin = ((j['zoom_min'] as num?) ?? 1).toDouble(),
        zoomMax = ((j['zoom_max'] as num?) ?? 1).toDouble(),
        talking = (j['talking'] as bool?) ?? false,
        mirrored = (j['mirrored'] as bool?) ?? false,
        tracking = j['tracking'] == null ? null : TrackInfo(j['tracking'] as Map<String, dynamic>);
  final TrackInfo? tracking;

  final int id;
  final String name;
  final String kind;
  final bool connected;
  final bool live;
  final bool next;
  final double fps;
  final int height;
  final double soundPercent;
  final int? battery;
  final double? temperature;
  final double zoom;
  final double zoomMin;
  final double zoomMax;
  final bool talking;

  /// The picture is shown mirrored (the camera's "Mirror picture" switch).
  final bool mirrored;

  bool get isPhone => kind == 'phone';

  String get kindLabel => switch (kind) {
        'phone' => 'Phone',
        'test_pattern' => 'Test pattern',
        'ndi' => 'NDI',
        'capture' => 'Capture card',
        _ => kind,
      };

  /// A short line on how the picture is arriving.
  String get health {
    if (!connected) return 'No picture';
    final size = height > 0 ? '${height}p · ' : '';
    return '$size${fps.round()} fps';
  }
}

class SourceInfo {
  SourceInfo(Map<String, dynamic> j)
      : kind = (j['kind'] as String?) ?? 'ndi',
        key = (j['key'] as String?) ?? '',
        name = (j['name'] as String?) ?? '',
        info = (j['info'] as String?) ?? '';
  final String kind;
  final String key;
  final String name;
  final String info;
}

class PairInfo {
  PairInfo(Map<String, dynamic> j)
      : deviceId = j['device_id'] as String,
        name = (j['name'] as String?) ?? 'Phone',
        model = (j['model'] as String?) ?? '',
        code = (j['code'] as String?) ?? '';
  final String deviceId;
  final String name;
  final String model;
  final String code;

  /// The code as the phone shows it: 123 456.
  String get spaced => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;
}

class ChannelInfo {
  ChannelInfo(Map<String, dynamic> j)
      : id = j['id'] as int,
        name = (j['name'] as String?) ?? '',
        input = j['input'] as int?,
        source = (j['source'] as String?) ?? 'camera',
        faderDb = ((j['fader_db'] as num?) ?? 0).toDouble(),
        mute = (j['mute'] as bool?) ?? false,
        peakDb = ((j['peak_db'] as num?) ?? -120).toDouble(),
        rmsDb = ((j['rms_db'] as num?) ?? -120).toDouble(),
        clipped = (j['clipped'] as bool?) ?? false,
        gainDb = ((j['gain_db'] as num?) ?? 0).toDouble(),
        highPassHz = ((j['high_pass_hz'] as num?) ?? 0).toDouble(),
        lowDb = ((j['low_db'] as num?) ?? 0).toDouble(),
        midDb = ((j['mid_db'] as num?) ?? 0).toDouble(),
        midHz = ((j['mid_hz'] as num?) ?? 2500).toDouble(),
        highDb = ((j['high_db'] as num?) ?? 0).toDouble(),
        leveller = (j['leveller'] as bool?) ?? false,
        pan = ((j['pan'] as num?) ?? 0).toDouble(),
        delayMs = ((j['delay_ms'] as num?) ?? 0).toDouble();
  final double gainDb;
  final double highPassHz;
  final double lowDb;
  final double midDb;
  final double midHz;
  final double highDb;
  final bool leveller;
  final double pan;
  final double delayMs;
  final int id;
  final String name;
  final int? input;

  /// 'desk' (a soundcard: the sound that goes out) or 'camera'.
  final String source;
  bool get isDesk => source == 'desk';
  final double faderDb;
  final bool mute;
  final double peakDb;
  final double rmsDb;
  final bool clipped;
}

class SoundDeviceInfo {
  SoundDeviceInfo(Map<String, dynamic> j)
      : name = (j['name'] as String?) ?? '',
        channels = (j['channels'] as int?) ?? 2,
        sampleRate = (j['sample_rate'] as int?) ?? 48000,
        isDefault = (j['is_default'] as bool?) ?? false,
        inUse = (j['in_use'] as bool?) ?? false;
  final String name;
  final int channels;
  final int sampleRate;
  final bool isDefault;
  final bool inUse;
}

class HubSnapshot {
  HubSnapshot(Map<String, dynamic> j)
      : name = (j['name'] as String?) ?? 'Zynko Hub',
        addresses = ((j['addresses'] as List?) ?? []).cast<String>(),
        port = (j['link_port'] as int?) ?? 0,
        inputs = ((j['inputs'] as List?) ?? [])
            .map((e) => InputInfo(e as Map<String, dynamic>))
            .toList(),
        pairing = ((j['pairing'] as List?) ?? [])
            .map((e) => PairInfo(e as Map<String, dynamic>))
            .toList(),
        problems = ((j['problems'] as List?) ?? []).cast<String>(),
        trackingReady = (j['tracking_ready'] as bool?) ?? false,
        soundcardSupported = (j['soundcard_supported'] as bool?) ?? false,
        soundDevices = ((j['sound_devices'] as List?) ?? [])
            .map((e) => SoundDeviceInfo(e as Map<String, dynamic>))
            .toList(),
        available = ((j['available'] as List?) ?? [])
            .map((e) => SourceInfo(e as Map<String, dynamic>))
            .toList(),
        live = (j['program'] as Map?)?['live'] as int?,
        next = (j['program'] as Map?)?['next'] as int?,
        black = ((j['program'] as Map?)?['black'] as bool?) ?? false,
        programFrames = ((j['program'] as Map?)?['frames'] as int?) ?? 0,
        programSkipped = ((j['program'] as Map?)?['skipped'] as int?) ?? 0,
        fps = (((j['program'] as Map?)?['fps'] as num?) ?? 30).toDouble(),
        preset = ((j['sound'] as Map?)?['preset'] as String?) ?? 'Preaching',
        masterDb = (((j['sound'] as Map?)?['master_db'] as num?) ?? 0).toDouble(),
        masterPeakDb = (((j['sound'] as Map?)?['master_peak_db'] as num?) ?? -120).toDouble(),
        masterRmsDb = (((j['sound'] as Map?)?['master_rms_db'] as num?) ?? -120).toDouble(),
        talkAll = ((j['sound'] as Map?)?['talk_all'] as bool?) ?? false,
        talkbackProblem = (j['sound'] as Map?)?['talkback_problem'] as String?,
        channels = (((j['sound'] as Map?)?['channels'] as List?) ?? [])
            .map((e) => ChannelInfo(e as Map<String, dynamic>))
            .toList();

  HubSnapshot.empty() : this(const {});

  final String name;
  final List<String> addresses;
  final int port;
  final List<InputInfo> inputs;
  final List<PairInfo> pairing;
  final List<String> problems;
  final bool trackingReady;
  final bool soundcardSupported;
  final List<SoundDeviceInfo> soundDevices;
  final List<SourceInfo> available;
  final int? live;
  final int? next;
  final bool black;
  final int programFrames;
  final int programSkipped;
  final double fps;
  final String preset;
  final double masterDb;
  final double masterPeakDb;
  final double masterRmsDb;
  final bool talkAll;

  /// Why talkback can't use this computer's microphone or speakers.
  final String? talkbackProblem;
  final List<ChannelInfo> channels;

  InputInfo? input(int? id) {
    if (id == null) return null;
    for (final i in inputs) {
      if (i.id == id) return i;
    }
    return null;
  }

  ChannelInfo? channel(int id) {
    for (final c in channels) {
      if (c.id == id) return c;
    }
    return null;
  }

  ChannelInfo? channelFor(int input) {
    for (final c in channels) {
      if (c.input == input) return c;
    }
    return null;
  }
}
