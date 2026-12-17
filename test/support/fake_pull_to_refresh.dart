import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class FakePullToRefresh extends PlatformPullToRefreshController {
  FakePullToRefresh(super.params) : super.implementation();
  int ends = 0;
  @override
  Future<void> endRefreshing() async {
    ends++;
  }

  @override
  Future<void> dispose({bool isKeepAlive = false}) async {}
}
