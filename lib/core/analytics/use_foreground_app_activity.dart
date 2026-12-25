import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'daily_app_activity.dart';

final _activity = DailyAppActivity((actor) async {
  final client = Supabase.instance.client;
  if (client.auth.currentSession?.user.id != actor) return false;
  return await client
          .rpc(
            'record_daily_app_activity',
            params: {'p_platform': 'mobile', 'p_expected_actor': actor},
          )
          .timeout(const Duration(seconds: 8)) ==
      true;
});

void useForegroundAppActivity(String? actor) {
  useEffect(() {
    if (actor == null ||
        kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.iOS &&
            defaultTargetPlatform != TargetPlatform.android)) {
      return null;
    }
    final binding = WidgetsBinding.instance;
    var active = true;
    Timer? timer;
    void observe() {
      if (!active || binding.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      // Nobody waits for it, so what the page needs goes first.
      timer?.cancel();
      timer = Timer(
        const Duration(seconds: 2),
        () => unawaited(_activity.observe(actor)),
      );
    }

    final listener = AppLifecycleListener(onResume: observe);
    binding.addPostFrameCallback((_) => observe());
    return () {
      active = false;
      timer?.cancel();
      listener.dispose();
    };
  }, [actor]);
}
