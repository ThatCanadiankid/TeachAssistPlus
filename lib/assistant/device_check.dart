/// Can this phone run the on-device AI, and which size should it get?
/// Pure Dart so it can be tested; the numbers come from `SystemBridge`.
library;

class DeviceInfo {
  const DeviceInfo({
    required this.totalRamBytes,
    required this.freeStorageBytes,
    required this.sdkInt,
    required this.abis,
    this.model = '',
  });

  final int totalRamBytes;
  final int freeStorageBytes;
  final int sdkInt;
  final List<String> abis;
  final String model;

  factory DeviceInfo.fromMap(Map<Object?, Object?> m) => DeviceInfo(
        totalRamBytes: (m['totalRam'] as num?)?.toInt() ?? 0,
        freeStorageBytes: (m['freeStorage'] as num?)?.toInt() ?? 0,
        sdkInt: (m['sdk'] as num?)?.toInt() ?? 0,
        abis: [for (final a in (m['abis'] as List?) ?? const []) '$a'],
        model: '${m['model'] ?? ''}',
      );
}

/// The two downloads on offer.
enum LocalTier { standard, lite }

class LocalTierInfo {
  const LocalTierInfo({
    required this.tier,
    required this.name,
    required this.modelName,
    required this.sizeBytes,
    required this.minRamBytes,
    required this.recommendedRamBytes,
    required this.description,
  });

  final LocalTier tier;
  final String name;
  final String modelName;
  final int sizeBytes;

  /// Phones report a little less than their advertised memory (an "8 GB"
  /// phone shows about 7.4 GB), so these thresholds leave some slack.
  final int minRamBytes;
  final int recommendedRamBytes;
  final String description;
}

const tierInfo = {
  LocalTier.standard: LocalTierInfo(
    tier: LocalTier.standard,
    name: 'Standard',
    modelName: 'Gemma 4 E2B',
    sizeBytes: 2588147712,
    minRamBytes: 5000000000, // "6 GB" phones
    recommendedRamBytes: 6800000000, // "8 GB" phones
    description: 'Smarter answers. Best on phones from the last few years.',
  ),
  LocalTier.lite: LocalTierInfo(
    tier: LocalTier.lite,
    name: 'Lite',
    modelName: 'Qwen3 0.6B',
    sizeBytes: 344671744,
    minRamBytes: 2600000000, // "3 GB" phones
    recommendedRamBytes: 3400000000, // "4 GB" phones
    description: 'Smaller and quicker to download. Simpler answers.',
  ),
};

enum CheckLevel { ok, warn, fail }

class DeviceCheck {
  const DeviceCheck(this.label, this.level, this.detail);
  final String label;
  final CheckLevel level;
  final String detail;
}

enum Verdict { recommended, mayBeSlow, unsupported }

class DeviceVerdict {
  const DeviceVerdict(this.tier, this.verdict, this.checks);
  final LocalTier tier;
  final Verdict verdict;
  final List<DeviceCheck> checks;
}

/// Android 11 (API 30) is the minimum for the on-device engine.
const minSdkForLocalAi = 30;

String androidVersion(int sdk) => switch (sdk) {
      <= 23 => 'Android 6 or older',
      24 => 'Android 7.0',
      25 => 'Android 7.1',
      26 => 'Android 8.0',
      27 => 'Android 8.1',
      28 => 'Android 9',
      29 => 'Android 10',
      30 => 'Android 11',
      31 => 'Android 12',
      32 => 'Android 12L',
      _ => 'Android ${sdk - 20}',
    };

/// "2.6 GB", "12 GB", or "345 MB" below a gigabyte.
String gb(num bytes) {
  if (bytes < 1e9) return '${(bytes / 1e6).round()} MB';
  final v = bytes / 1e9;
  return v >= 10 ? '${v.round()} GB' : '${v.toStringAsFixed(1)} GB';
}

DeviceVerdict evaluateDevice(DeviceInfo d, LocalTier tier) {
  final t = tierInfo[tier]!;
  final checks = <DeviceCheck>[
    d.sdkInt >= minSdkForLocalAi
        ? DeviceCheck('Android version', CheckLevel.ok, androidVersion(d.sdkInt))
        : DeviceCheck('Android version', CheckLevel.fail,
            'Needs Android 11 or newer. This phone has ${androidVersion(d.sdkInt)}.'),
    d.abis.contains('arm64-v8a')
        ? const DeviceCheck('Processor', CheckLevel.ok, '64-bit ARM')
        : const DeviceCheck('Processor', CheckLevel.fail, 'Needs a 64-bit ARM processor.'),
    if (d.totalRamBytes >= t.recommendedRamBytes)
      DeviceCheck('Memory', CheckLevel.ok, '${gb(d.totalRamBytes)} RAM')
    else if (d.totalRamBytes >= t.minRamBytes)
      DeviceCheck('Memory', CheckLevel.warn, '${gb(d.totalRamBytes)} RAM: it will work, but may be slow.')
    else
      DeviceCheck('Memory', CheckLevel.fail,
          '${gb(d.totalRamBytes)} RAM is not enough (needs about ${gb(t.minRamBytes + 400000000)}).'),
    if (d.freeStorageBytes >= t.sizeBytes + 1000000000)
      DeviceCheck('Storage', CheckLevel.ok, '${gb(d.freeStorageBytes)} free, needs ${gb(t.sizeBytes)}')
    else if (d.freeStorageBytes >= t.sizeBytes + 200000000)
      DeviceCheck('Storage', CheckLevel.warn,
          '${gb(d.freeStorageBytes)} free; the download needs ${gb(t.sizeBytes)}, which leaves very little space.')
    else
      DeviceCheck('Storage', CheckLevel.fail,
          'Needs ${gb(t.sizeBytes + 200000000)} free; only ${gb(d.freeStorageBytes)} is free.'),
  ];
  final verdict = checks.any((c) => c.level == CheckLevel.fail)
      ? Verdict.unsupported
      : checks.any((c) => c.level == CheckLevel.warn)
          ? Verdict.mayBeSlow
          : Verdict.recommended;
  return DeviceVerdict(tier, verdict, checks);
}

/// The best tier for this phone: Standard when it runs well, otherwise Lite
/// when that does, otherwise whichever works at all (or Standard's failing
/// verdict, to explain why).
DeviceVerdict recommendTier(DeviceInfo d) {
  final standard = evaluateDevice(d, LocalTier.standard);
  if (standard.verdict == Verdict.recommended) return standard;
  final lite = evaluateDevice(d, LocalTier.lite);
  if (lite.verdict == Verdict.recommended) return lite;
  if (standard.verdict == Verdict.mayBeSlow) return standard;
  if (lite.verdict == Verdict.mayBeSlow) return lite;
  return lite;
}
