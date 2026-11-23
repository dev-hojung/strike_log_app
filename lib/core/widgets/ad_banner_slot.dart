import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../services/ads_service.dart';

/// 하단 고정 배너 슬롯 (업무 #18 F-S2 / 디자인 S-1·S-2).
///
/// 구성: 16dp 안전 간격 + 1dp 구분선 + 50dp 배너 + 하단 SafeArea.
/// - 배너를 쓸 수 없으면(광고 비활성, release 배너 ID 미설정, 동의 거부) 아무것도 그리지 않는다.
/// - 로드 중에는 자리를 미리 확보해 탭 바가 갑자기 위로 밀리지 않게 하고,
///   로드에 실패하면 슬롯 전체를 접는다(빈 칸을 남기지 않음, AC-S8).
/// - 점수 입력(FrameEntryPage) 등 입력 화면에는 넣지 않는다(AC-S6).
class AdBannerSlot extends StatefulWidget {
  const AdBannerSlot({super.key, this.onVisibleChanged});

  /// 슬롯이 보이는지(true) / 접혔는지(false). 상위 레이아웃이 SafeArea를 조정할 때 쓴다.
  final ValueChanged<bool>? onVisibleChanged;

  static const double gap = 16;
  static const double bannerHeight = 50;

  @override
  State<AdBannerSlot> createState() => _AdBannerSlotState();
}

class _AdBannerSlotState extends State<AdBannerSlot> {
  BannerAd? _ad;
  bool _loaded = false;
  late bool _visible = AdsService.instance.bannerPossible;

  @override
  void initState() {
    super.initState();
    if (_visible) _load();
  }

  Future<void> _load() async {
    final ads = AdsService.instance;
    await ads.ready;
    if (!mounted) return;
    final id = ads.bannerAdUnitId;
    if (id == null) {
      _collapse();
      return;
    }
    final started = DateTime.now();
    ads.log.log('ad_request', {'format': 'banner', 'placement': 'main_tab'});
    final ad = BannerAd(
      adUnitId: id,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (_) {
          ads.log.log('ad_loaded', {
            'format': 'banner',
            'placement': 'main_tab',
            'latency_ms': DateTime.now().difference(started).inMilliseconds,
          });
          if (mounted) setState(() => _loaded = true);
        },
        onAdImpression: (_) => ads.log
            .log('ad_impression', {'format': 'banner', 'placement': 'main_tab'}),
        onAdFailedToLoad: (a, err) {
          a.dispose();
          ads.log.log('ad_load_failed', {
            'format': 'banner',
            'placement': 'main_tab',
            'error_code': err.code,
            'error_domain': err.domain,
          });
          _ad = null;
          _collapse();
        },
      ),
    );
    _ad = ad;
    ad.load();
  }

  void _collapse() {
    if (!mounted || !_visible) return;
    setState(() => _visible = false);
    widget.onVisibleChanged?.call(false);
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final ad = _ad;
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: AdBannerSlot.gap - 1),
            Divider(height: 1, thickness: 1, color: theme.dividerColor),
            SizedBox(
              height: AdBannerSlot.bannerHeight,
              width: double.infinity,
              child: (_loaded && ad != null)
                  ? Center(
                      child: SizedBox(
                        width: ad.size.width.toDouble(),
                        height: ad.size.height.toDouble(),
                        child: AdWidget(ad: ad),
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
