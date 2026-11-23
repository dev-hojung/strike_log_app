import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import '../services/ad_policy.dart';
import '../services/ads_service.dart';

/// 광고 진단 화면 (디자인 S-D, **debug/profile 빌드 전용**).
///
/// QA·운영자가 정책 게이트 상태와 최근 광고 이벤트 50건을 앱 안에서 확인한다.
/// release 빌드에서는 진입 버튼이 없고, 열려도 내용을 보여주지 않는다(AC-S10).
/// 개발 전용 화면이라 문구는 다국어 대상이 아니다(PRD AC-S11 예외).
class AdDiagnosticsPage extends StatefulWidget {
  const AdDiagnosticsPage({super.key});

  /// release에서는 false — 진입점을 만들 때 이 값을 확인한다.
  static bool get available => !kReleaseMode;

  @override
  State<AdDiagnosticsPage> createState() => _AdDiagnosticsPageState();
}

class _AdDiagnosticsPageState extends State<AdDiagnosticsPage> {
  Duration _remaining = Duration.zero;

  AdsService get _ads => AdsService.instance;
  AdPolicy? get _policy => _ads.policy;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final r = await _policy?.remainingCooldown() ?? Duration.zero;
    if (mounted) setState(() => _remaining = r);
  }

  Color _eventColor(String name) {
    switch (name) {
      case 'ad_impression':
      case 'ad_loaded':
        return Colors.green;
      case 'ad_skipped':
        return Colors.orange;
      case 'ad_load_failed':
      case 'ad_show_failed':
        return Colors.red;
      default:
        return Colors.blueGrey;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AdDiagnosticsPage.available) {
      return const Scaffold(body: SizedBox.shrink());
    }
    final p = _policy;
    final events = _ads.log.events;
    String two(int v) => v.toString().padLeft(2, '0');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ad diagnostics (DEBUG)'),
        actions: [
          IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: const Color(0xFF451A03),
            child: const Text(
              'DEBUG BUILD ONLY · Google test ad IDs · not included in release',
              style: TextStyle(color: Color(0xFFFEF3C7)),
            ),
          ),
          const SizedBox(height: 16),
          Text('sessionCount: ${p?.sessionCount ?? '-'}'
              '${(p?.isFirstSession ?? true) ? ' (first session)' : ''}'),
          Text('cooldown: ${p?.cooldown.inSeconds ?? '-'}s, '
              'remaining: ${_remaining.inSeconds}s'),
          Text('UMP canRequestAds: ${_ads.canRequestAds}'),
          Text('banner possible: ${_ads.bannerPossible}'),
          const Divider(height: 32),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Short cooldown (10s)'),
            value: p?.debugUseShortCooldown ?? false,
            onChanged: p == null
                ? null
                : (v) {
                    p.debugUseShortCooldown = v;
                    _refresh();
                  },
          ),
          Row(
            children: [
              const Text('Force session: '),
              for (final v in <int?>[null, 1, 2, 3])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(v == null ? 'real' : '$v'),
                    selected: p?.debugSessionOverride == v,
                    onSelected: p == null
                        ? null
                        : (_) => setState(() => p.debugSessionOverride = v),
                  ),
                ),
            ],
          ),
          Row(
            children: [
              OutlinedButton(
                onPressed: p == null
                    ? null
                    : () async {
                        await p.debugResetCooldown();
                        _refresh();
                      },
                child: const Text('Reset cooldown'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () => setState(_ads.log.clear),
                child: const Text('Clear log'),
              ),
            ],
          ),
          const Divider(height: 32),
          if (events.isEmpty)
            const Text('No ad events yet. Save a game or open Home.'),
          for (final e in events)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Text(
                '${two(e.at.hour)}:${two(e.at.minute)}:${two(e.at.second)}',
                style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()]),
              ),
              title: Text(e.name,
                  style: TextStyle(
                      color: _eventColor(e.name),
                      fontWeight: FontWeight.w600)),
              subtitle: Text(e.params.entries
                  .map((kv) => '${kv.key}=${kv.value}')
                  .join(', ')),
            ),
        ],
      ),
    );
  }
}
