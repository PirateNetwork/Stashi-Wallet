import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Stashi's own 24-unit, round-stroke icon family. Material IconData is accepted
/// only as a semantic identifier so existing feature code keeps its API. No
/// Material font glyph is rendered. Unknown identifiers deliberately render a
/// question mark, rather than silently suggesting an unrelated wallet action.
class PIcon extends StatelessWidget {
  const PIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
    this.textDirection,
    this.fill,
    this.weight,
    this.grade,
    this.opticalSize,
    this.shadows,
    this.applyTextScaling,
  });
  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;
  final TextDirection? textDirection;
  final double? fill;
  final double? weight;
  final double? grade;
  final double? opticalSize;
  final List<Shadow>? shadows;
  final bool? applyTextScaling;

  static final Map<IconData, StashiGlyph> glyphs = Map.unmodifiable({
    Icons.home: StashiGlyph.home,
    Icons.home_outlined: StashiGlyph.home,
    Icons.account_balance_wallet: StashiGlyph.wallet,
    Icons.account_balance_wallet_outlined: StashiGlyph.wallet,
    Icons.account_tree_outlined: StashiGlyph.account,
    Icons.account_balance_outlined: StashiGlyph.bank,
    Icons.add: StashiGlyph.add,
    Icons.add_circle_outline: StashiGlyph.add,
    Icons.playlist_add: StashiGlyph.add,
    Icons.remove: StashiGlyph.remove,
    Icons.remove_circle_outline: StashiGlyph.remove,
    Icons.arrow_back: StashiGlyph.left,
    Icons.chevron_left: StashiGlyph.left,
    Icons.arrow_forward_ios: StashiGlyph.right,
    Icons.arrow_forward_rounded: StashiGlyph.right,
    Icons.chevron_right: StashiGlyph.right,
    Icons.arrow_downward: StashiGlyph.down,
    Icons.arrow_upward: StashiGlyph.up,
    Icons.arrow_drop_down: StashiGlyph.chevronDown,
    Icons.expand_more: StashiGlyph.chevronDown,
    Icons.keyboard_arrow_down: StashiGlyph.chevronDown,
    Icons.north_east: StashiGlyph.northEast,
    Icons.north_east_rounded: StashiGlyph.northEast,
    Icons.send: StashiGlyph.northEast,
    Icons.south_west: StashiGlyph.southWest,
    Icons.south_west_rounded: StashiGlyph.southWest,
    Icons.article: StashiGlyph.document,
    Icons.article_outlined: StashiGlyph.document,
    Icons.note_outlined: StashiGlyph.document,
    Icons.receipt_long: StashiGlyph.document,
    Icons.receipt_long_outlined: StashiGlyph.document,
    Icons.request_quote_outlined: StashiGlyph.document,
    Icons.backup_outlined: StashiGlyph.backup,
    Icons.cloud_download_outlined: StashiGlyph.backup,
    Icons.block: StashiGlyph.block,
    Icons.bookmark_border: StashiGlyph.bookmark,
    Icons.label_outline: StashiGlyph.bookmark,
    Icons.brightness_auto_outlined: StashiGlyph.brightness,
    Icons.bug_report_outlined: StashiGlyph.bug,
    Icons.cake_outlined: StashiGlyph.birthday,
    Icons.calendar_today: StashiGlyph.calendar,
    Icons.candlestick_chart_outlined: StashiGlyph.chart,
    Icons.check: StashiGlyph.check,
    Icons.check_box: StashiGlyph.checkBox,
    Icons.check_box_outline_blank: StashiGlyph.box,
    Icons.crop_square: StashiGlyph.box,
    Icons.crop_square_outlined: StashiGlyph.box,
    Icons.check_circle: StashiGlyph.checkCircle,
    Icons.check_circle_outline: StashiGlyph.checkCircle,
    Icons.circle: StashiGlyph.filledCircle,
    Icons.circle_outlined: StashiGlyph.circle,
    Icons.radio_button_unchecked: StashiGlyph.circle,
    Icons.radio_button_checked: StashiGlyph.selected,
    Icons.cancel_outlined: StashiGlyph.close,
    Icons.clear: StashiGlyph.close,
    Icons.close: StashiGlyph.close,
    Icons.code: StashiGlyph.code,
    Icons.code_outlined: StashiGlyph.code,
    Icons.commit: StashiGlyph.commit,
    Icons.contacts_outlined: StashiGlyph.contacts,
    Icons.content_paste: StashiGlyph.clipboard,
    Icons.content_paste_outlined: StashiGlyph.clipboard,
    // Icons.paste is the same IconData as Icons.content_paste.
    Icons.copy: StashiGlyph.copy,
    Icons.copy_all_outlined: StashiGlyph.copy,
    Icons.copy_outlined: StashiGlyph.copy,
    Icons.currency_bitcoin: StashiGlyph.coin,
    Icons.currency_exchange: StashiGlyph.exchange,
    Icons.swap_horiz: StashiGlyph.exchange,
    Icons.swap_vert: StashiGlyph.exchange,
    Icons.dark_mode_outlined: StashiGlyph.moon,
    Icons.delete: StashiGlyph.delete,
    Icons.delete_outline: StashiGlyph.delete,
    Icons.dns_outlined: StashiGlyph.server,
    Icons.download_rounded: StashiGlyph.download,
    Icons.file_download_outlined: StashiGlyph.download,
    Icons.system_update_alt_rounded: StashiGlyph.download,
    Icons.edit: StashiGlyph.edit,
    Icons.edit_note: StashiGlyph.edit,
    Icons.edit_note_rounded: StashiGlyph.edit,
    Icons.edit_outlined: StashiGlyph.edit,
    Icons.emergency: StashiGlyph.alert,
    Icons.error: StashiGlyph.alert,
    Icons.error_outline: StashiGlyph.alert,
    Icons.pause_circle_outline: StashiGlyph.pause,
    Icons.info: StashiGlyph.info,
    Icons.info_outline: StashiGlyph.info,
    Icons.info_outline_rounded: StashiGlyph.info,
    Icons.info_outlined: StashiGlyph.info,
    Icons.fact_check_outlined: StashiGlyph.proof,
    Icons.verified_outlined: StashiGlyph.proof,
    Icons.favorite: StashiGlyph.heart,
    Icons.filter_list: StashiGlyph.filter,
    Icons.filter_list_off: StashiGlyph.filter,
    Icons.tune_rounded: StashiGlyph.filter,
    Icons.fingerprint: StashiGlyph.fingerprint,
    Icons.flashlight_off: StashiGlyph.torchOff,
    Icons.flashlight_on: StashiGlyph.torch,
    Icons.folder_open_outlined: StashiGlyph.folder,
    Icons.archive_outlined: StashiGlyph.folder,
    Icons.unarchive_outlined: StashiGlyph.folder,
    Icons.inbox: StashiGlyph.folder,
    Icons.gpp_bad: StashiGlyph.shieldBad,
    Icons.gpp_bad_outlined: StashiGlyph.shieldBad,
    Icons.gpp_maybe_outlined: StashiGlyph.shieldWarning,
    Icons.grid_view_outlined: StashiGlyph.grid,
    Icons.grid_view_rounded: StashiGlyph.grid,
    Icons.view_module: StashiGlyph.grid,
    Icons.history: StashiGlyph.history,
    Icons.history_outlined: StashiGlyph.history,
    Icons.hourglass_top_outlined: StashiGlyph.hourglass,
    Icons.hub_outlined: StashiGlyph.network,
    Icons.image_search: StashiGlyph.image,
    Icons.ios_share: StashiGlyph.share,
    Icons.share: StashiGlyph.share,
    Icons.key: StashiGlyph.key,
    Icons.key_outlined: StashiGlyph.key,
    Icons.vpn_key_outlined: StashiGlyph.key,
    Icons.language_outlined: StashiGlyph.globe,
    Icons.public: StashiGlyph.globe,
    Icons.public_outlined: StashiGlyph.globe,
    Icons.light_mode_outlined: StashiGlyph.sun,
    Icons.link: StashiGlyph.link,
    Icons.lock: StashiGlyph.lock,
    Icons.lock_outline: StashiGlyph.lock,
    Icons.lock_outlined: StashiGlyph.lock,
    Icons.lock_open: StashiGlyph.unlock,
    Icons.lock_reset_outlined: StashiGlyph.lockReset,
    Icons.manage_search_outlined: StashiGlyph.search,
    Icons.search: StashiGlyph.search,
    Icons.search_off: StashiGlyph.searchOff,
    Icons.merge_type_outlined: StashiGlyph.merge,
    Icons.more_horiz: StashiGlyph.more,
    Icons.more_vert: StashiGlyph.moreVertical,
    Icons.no_photography_outlined: StashiGlyph.cameraOff,
    Icons.open_in_new: StashiGlyph.external,
    Icons.palette_outlined: StashiGlyph.palette,
    Icons.person_add_outlined: StashiGlyph.personAdd,
    Icons.photo_camera: StashiGlyph.camera,
    Icons.pin_outlined: StashiGlyph.pin,
    Icons.power_settings_new: StashiGlyph.power,
    Icons.push_pin: StashiGlyph.pushPinFilled,
    Icons.push_pin_outlined: StashiGlyph.pushPin,
    Icons.qr_code: StashiGlyph.qr,
    Icons.qr_code_2: StashiGlyph.qr,
    Icons.qr_code_2_outlined: StashiGlyph.qr,
    Icons.qr_code_scanner: StashiGlyph.scan,
    Icons.refresh: StashiGlyph.refresh,
    Icons.refresh_outlined: StashiGlyph.refresh,
    Icons.replay: StashiGlyph.refresh,
    Icons.restart_alt: StashiGlyph.refresh,
    Icons.router_outlined: StashiGlyph.router,
    Icons.save_outlined: StashiGlyph.save,
    Icons.security: StashiGlyph.shield,
    Icons.security_outlined: StashiGlyph.shield,
    Icons.shield_outlined: StashiGlyph.shield,
    Icons.verified_user: StashiGlyph.shield,
    Icons.verified_user_outlined: StashiGlyph.shield,
    Icons.vpn_lock_outlined: StashiGlyph.shield,
    Icons.settings: StashiGlyph.settings,
    Icons.settings_outlined: StashiGlyph.settings,
    Icons.smart_button: StashiGlyph.button,
    Icons.speed: StashiGlyph.speed,
    Icons.star: StashiGlyph.starFilled,
    Icons.star_border: StashiGlyph.star,
    Icons.sync: StashiGlyph.sync,
    Icons.sync_rounded: StashiGlyph.sync,
    Icons.sync_disabled: StashiGlyph.syncOff,
    Icons.access_time: StashiGlyph.timer,
    Icons.timer: StashiGlyph.timer,
    Icons.timer_outlined: StashiGlyph.timer,
    Icons.timer_off_outlined: StashiGlyph.timerOff,
    Icons.translate: StashiGlyph.language,
    Icons.visibility: StashiGlyph.eye,
    Icons.visibility_outlined: StashiGlyph.eye,
    Icons.visibility_off: StashiGlyph.eyeOff,
    Icons.visibility_off_outlined: StashiGlyph.eyeOff,
    Icons.warning: StashiGlyph.warning,
    Icons.warning_amber: StashiGlyph.warning,
    Icons.warning_amber_outlined: StashiGlyph.warning,
    Icons.warning_amber_rounded: StashiGlyph.warning,
    Icons.warning_rounded: StashiGlyph.warning,
    Icons.wifi_tethering_off_outlined: StashiGlyph.wifiOff,
    Icons.animation: StashiGlyph.motion,
  });

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final extent = size ?? theme.size ?? 24;
    final effectiveColor = (color ?? theme.color ?? const Color(0xFFF4F3ED))
        .withValues(
          alpha:
              (color ?? theme.color ?? const Color(0xFFF4F3ED)).a *
              (theme.opacity ?? 1),
        );
    final direction = textDirection ?? Directionality.maybeOf(context);
    return Semantics(
      label: semanticLabel,
      excludeSemantics: true,
      child: Align(
        widthFactor: 1,
        heightFactor: 1,
        child: SizedBox.square(
          dimension: extent,
          child: icon == null
              ? null
              : CustomPaint(
                  painter: StashiIconPainter(
                    glyph: glyphs[icon] ?? StashiGlyph.unknown,
                    color: effectiveColor,
                    mirror:
                        icon!.matchTextDirection &&
                        direction == TextDirection.rtl,
                  ),
                ),
        ),
      ),
    );
  }
}

enum StashiGlyph {
  home,
  wallet,
  account,
  bank,
  add,
  remove,
  left,
  right,
  down,
  up,
  chevronDown,
  northEast,
  southWest,
  document,
  backup,
  block,
  bookmark,
  brightness,
  bug,
  birthday,
  calendar,
  chart,
  check,
  checkBox,
  box,
  checkCircle,
  circle,
  filledCircle,
  selected,
  close,
  code,
  commit,
  contacts,
  clipboard,
  copy,
  coin,
  exchange,
  moon,
  delete,
  server,
  download,
  edit,
  alert,
  pause,
  info,
  proof,
  heart,
  filter,
  fingerprint,
  torchOff,
  torch,
  folder,
  shieldBad,
  shieldWarning,
  grid,
  history,
  hourglass,
  network,
  image,
  share,
  key,
  globe,
  sun,
  link,
  lock,
  unlock,
  lockReset,
  search,
  searchOff,
  merge,
  more,
  moreVertical,
  cameraOff,
  external,
  palette,
  personAdd,
  camera,
  pin,
  power,
  pushPin,
  pushPinFilled,
  qr,
  scan,
  refresh,
  router,
  save,
  shield,
  settings,
  button,
  speed,
  star,
  starFilled,
  sync,
  syncOff,
  timer,
  timerOff,
  language,
  eye,
  eyeOff,
  warning,
  wifiOff,
  motion,
  unknown,
}

/// A uniform viewport is important: parent alignment slots can be wider than
/// the intended glyph. Never independently scale the x and y axes.
class StashiIconPainter extends CustomPainter {
  const StashiIconPainter({
    required this.glyph,
    required this.color,
    this.mirror = false,
  });
  final StashiGlyph glyph;
  final Color color;
  final bool mirror;

  static Rect viewportFor(Size size) {
    final side = math.min(size.width, size.height);
    return Rect.fromLTWH(
      (size.width - side) / 2,
      (size.height - side) / 2,
      side,
      side,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final viewport = viewportFor(size);
    if (viewport.isEmpty) return;
    canvas
      ..save()
      ..translate(viewport.left, viewport.top)
      ..scale(viewport.width / 24);
    if (mirror) {
      canvas
        ..translate(24, 0)
        ..scale(-1, 1);
    }
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void line(double x, double y, double x2, double y2) =>
        canvas.drawLine(Offset(x, y), Offset(x2, y2), p);
    void path(List<double> v, {bool close = false}) {
      final q = Path()..moveTo(v[0], v[1]);
      for (var i = 2; i < v.length; i += 2) {
        q.lineTo(v[i], v[i + 1]);
      }
      if (close) q.close();
      canvas.drawPath(q, p);
    }

    void rect(double x, double y, double w, double h, [double r = 2]) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          p,
        );
    void circle(double x, double y, double r) =>
        canvas.drawCircle(Offset(x, y), r, p);
    void dot(double x, double y, [double r = 0.9]) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = color);
    void arrow({required bool up}) {
      line(12, 4, 12, 20);
      path(up ? [6, 10, 12, 4, 18, 10] : [6, 14, 12, 20, 18, 14]);
    }

    void shield() => canvas.drawPath(
      Path()
        ..moveTo(12, 3)
        ..lineTo(20, 6)
        ..lineTo(19, 13)
        ..quadraticBezierTo(18, 18, 12, 21)
        ..quadraticBezierTo(6, 18, 5, 13)
        ..lineTo(4, 6)
        ..close(),
      p,
    );
    void document() {
      path([14, 3, 5, 3, 5, 21, 19, 21, 19, 8, 14, 3], close: true);
      path([14, 3, 14, 8, 19, 8]);
    }

    void magnify() {
      circle(10.5, 10.5, 6.5);
      line(15.3, 15.3, 21, 21);
    }

    void clock() {
      circle(12, 12, 8.5);
      path([12, 7, 12, 12, 15.5, 14]);
    }

    void eye() {
      canvas.drawPath(
        Path()
          ..moveTo(2, 12)
          ..quadraticBezierTo(12, -1, 22, 12)
          ..quadraticBezierTo(12, 25, 2, 12),
        p,
      );
      circle(12, 12, 3);
    }

    void refresh() {
      const arc = Rect.fromLTWH(4, 4, 16, 16);
      const gap = math.pi / 6;
      final tip = Offset(12 + 8 * math.cos(gap), 12 - 8 * math.sin(gap));
      canvas.drawArc(arc, gap, 2 * math.pi - 2 * gap, false, p);
      path([tip.dx, tip.dy - 4, tip.dx, tip.dy, tip.dx - 4, tip.dy]);
    }

    switch (glyph) {
      case StashiGlyph.home:
        path([3, 10, 12, 3, 21, 10]);
        path([5, 9, 5, 21, 10, 21, 10, 14, 14, 14, 14, 21, 19, 21, 19, 9]);
      case StashiGlyph.wallet:
        rect(3, 6, 18, 14, 3);
        path([4, 7, 4, 4, 17, 4]);
        rect(15, 11, 7, 5, 1.5);
        dot(18, 13.5);
      case StashiGlyph.account:
        rect(8, 3, 8, 5, 1);
        rect(2, 16, 8, 5, 1);
        rect(14, 16, 8, 5, 1);
        path([12, 8, 12, 12, 6, 12, 6, 16]);
        path([12, 12, 18, 12, 18, 16]);
      case StashiGlyph.bank:
        path([3, 9, 12, 3, 21, 9, 3, 9], close: true);
        line(3, 21, 21, 21);
        for (final x in [6.0, 12.0, 18.0]) {
          line(x, 12, x, 18);
        }
      case StashiGlyph.add:
        line(12, 5, 12, 19);
        line(5, 12, 19, 12);
      case StashiGlyph.remove:
        line(5, 12, 19, 12);
      case StashiGlyph.left:
        path([11, 5, 4, 12, 11, 19]);
        line(4, 12, 21, 12);
      case StashiGlyph.right:
        path([10, 5, 17, 12, 10, 19]);
      case StashiGlyph.down:
        arrow(up: false);
      case StashiGlyph.up:
        arrow(up: true);
      case StashiGlyph.chevronDown:
        path([6, 9, 12, 15, 18, 9]);
      case StashiGlyph.northEast:
        path([5, 19, 19, 5, 9, 5]);
        line(19, 5, 19, 15);
      case StashiGlyph.southWest:
        path([19, 5, 5, 19, 5, 9]);
        line(5, 19, 15, 19);
      case StashiGlyph.document:
        document();
        line(8, 12, 16, 12);
        line(8, 16, 14, 16);
      case StashiGlyph.backup:
        path([5, 18, 4, 18]);
        canvas.drawPath(
          Path()
            ..moveTo(4, 18)
            ..cubicTo(-1, 12, 5, 7, 9, 9)
            ..cubicTo(10, 1, 22, 4, 20, 11)
            ..cubicTo(25, 14, 22, 18, 20, 18),
          p,
        );
        path([8, 15, 12, 19, 16, 15]);
        line(12, 11, 12, 19);
      case StashiGlyph.block:
        circle(12, 12, 9);
        line(5.6, 5.6, 18.4, 18.4);
      case StashiGlyph.bookmark:
        path([6, 3, 18, 3, 18, 21, 12, 17, 6, 21, 6, 3], close: true);
      case StashiGlyph.brightness:
        circle(12, 12, 4);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          line(
            12 + 7 * math.cos(a),
            12 + 7 * math.sin(a),
            12 + 9 * math.cos(a),
            12 + 9 * math.sin(a),
          );
        }
      case StashiGlyph.bug:
        rect(7, 6, 10, 14, 5);
        line(9, 3, 11, 6);
        line(15, 3, 13, 6);
        for (final y in [9.0, 13.0, 17.0]) {
          line(3, y, 7, y);
          line(17, y, 21, y);
        }
        line(12, 9, 12, 17);
      case StashiGlyph.birthday:
        rect(3, 11, 18, 10, 2);
        line(8, 11, 8, 7);
        line(16, 11, 16, 7);
        circle(8, 4.5, 1);
        circle(16, 4.5, 1);
        path([3, 15, 6, 17, 9, 15, 12, 17, 15, 15, 18, 17, 21, 15]);
      case StashiGlyph.calendar:
        rect(3, 5, 18, 16, 2);
        line(3, 10, 21, 10);
        line(7, 3, 7, 7);
        line(17, 3, 17, 7);
        dot(8, 14);
        dot(12, 14);
        dot(16, 14);
        dot(8, 18);
      case StashiGlyph.chart:
        line(6, 3, 6, 21);
        rect(4, 7, 4, 7, 1);
        line(12, 3, 12, 21);
        rect(10, 5, 4, 8, 1);
        line(18, 3, 18, 21);
        rect(16, 11, 4, 6, 1);
      case StashiGlyph.check:
        path([5, 12, 10, 17, 20, 7]);
      case StashiGlyph.checkBox:
        rect(3, 3, 18, 18, 4);
        path([7, 12, 10.5, 15.5, 17, 8.5]);
      case StashiGlyph.box:
        rect(3, 3, 18, 18, 4);
      case StashiGlyph.checkCircle:
        circle(12, 12, 9);
        path([7, 12, 10.5, 15.5, 17, 8.5]);
      case StashiGlyph.circle:
        circle(12, 12, 8);
      case StashiGlyph.filledCircle:
        dot(12, 12, 8);
      case StashiGlyph.selected:
        circle(12, 12, 8);
        dot(12, 12, 4);
      case StashiGlyph.close:
        line(6, 6, 18, 18);
        line(18, 6, 6, 18);
      case StashiGlyph.code:
        path([8, 5, 2, 12, 8, 19]);
        path([16, 5, 22, 12, 16, 19]);
        line(14, 4, 10, 20);
      case StashiGlyph.commit:
        circle(12, 12, 4);
        line(2, 12, 8, 12);
        line(16, 12, 22, 12);
      case StashiGlyph.contacts:
        rect(5, 3, 15, 18, 2);
        circle(12, 9, 2.5);
        canvas.drawArc(
          const Rect.fromLTWH(8, 13, 8, 6),
          math.pi,
          math.pi,
          false,
          p,
        );
        line(2, 7, 5, 7);
        line(2, 12, 5, 12);
        line(2, 17, 5, 17);
      case StashiGlyph.clipboard:
        rect(5, 5, 14, 16, 2);
        rect(8, 3, 8, 4, 1);
        line(9, 12, 15, 12);
        line(9, 16, 13, 16);
      case StashiGlyph.copy:
        rect(8, 8, 13, 13, 2);
        path([16, 5, 16, 3, 3, 3, 3, 16, 5, 16]);
      case StashiGlyph.coin:
        circle(12, 12, 9);
        path([10, 6, 10, 18]);
        canvas.drawPath(
          Path()
            ..moveTo(8, 7)
            ..lineTo(14, 7)
            ..cubicTo(18, 7, 18, 12, 14, 12)
            ..lineTo(10, 12)
            ..moveTo(14, 12)
            ..cubicTo(19, 12, 19, 17, 14, 17)
            ..lineTo(8, 17),
          p,
        );
      case StashiGlyph.exchange:
        path([3, 7, 20, 7, 16, 3]);
        path([21, 17, 4, 17, 8, 21]);
      case StashiGlyph.moon:
        canvas.drawPath(
          Path()
            ..moveTo(19, 15)
            ..cubicTo(8, 18, 6, 8, 10, 3)
            ..cubicTo(-2, 7, 3, 24, 15, 20)
            ..quadraticBezierTo(18, 18, 19, 15),
          p,
        );
      case StashiGlyph.delete:
        path([4, 6, 20, 6]);
        path([6, 6, 7, 21, 17, 21, 18, 6]);
        path([9, 6, 9, 3, 15, 3, 15, 6]);
        line(10, 10, 10, 17);
        line(14, 10, 14, 17);
      case StashiGlyph.server:
        rect(3, 3, 18, 7, 2);
        rect(3, 14, 18, 7, 2);
        dot(7, 6.5);
        dot(7, 17.5);
        line(12, 6.5, 17, 6.5);
        line(12, 17.5, 17, 17.5);
      case StashiGlyph.download:
        path([6, 11, 12, 17, 18, 11]);
        line(12, 3, 12, 17);
        path([3, 17, 3, 21, 21, 21, 21, 17]);
      case StashiGlyph.edit:
        path([4, 16, 16, 4, 20, 8, 8, 20, 3, 21, 4, 16], close: true);
        line(13, 7, 17, 11);
      case StashiGlyph.alert:
        circle(12, 12, 9);
        line(12, 7, 12, 13);
        dot(12, 17);
      case StashiGlyph.pause:
        circle(12, 12, 9);
        line(10, 9, 10, 15);
        line(14, 9, 14, 15);
      case StashiGlyph.info:
        circle(12, 12, 9);
        line(12, 11, 12, 17);
        dot(12, 7);
      case StashiGlyph.proof:
        document();
        path([8, 14, 11, 17, 16, 11]);
      case StashiGlyph.heart:
        canvas.drawPath(
          Path()
            ..moveTo(12, 21)
            ..cubicTo(-6, 9, 5, -1, 12, 7)
            ..cubicTo(19, -1, 30, 9, 12, 21),
          p,
        );
      case StashiGlyph.filter:
        line(3, 6, 21, 6);
        line(6, 12, 18, 12);
        line(9, 18, 15, 18);
        dot(8, 6, 1.8);
        dot(15, 12, 1.8);
      case StashiGlyph.fingerprint:
        canvas.drawPath(
          Path()
            ..moveTo(4, 13)
            ..cubicTo(2, 0, 22, 0, 20, 13)
            ..moveTo(7, 17)
            ..cubicTo(7, 13, 5, 8, 12, 8)
            ..cubicTo(19, 8, 15, 18, 19, 19)
            ..moveTo(11, 21)
            ..cubicTo(8, 16, 10, 11, 12, 12)
            ..cubicTo(14, 13, 11, 19, 15, 22),
          p,
        );
      case StashiGlyph.torchOff:
      case StashiGlyph.torch:
        path([
          7,
          3,
          17,
          3,
          17,
          7,
          14,
          10,
          14,
          21,
          10,
          21,
          10,
          10,
          7,
          7,
          7,
          3,
        ], close: true);
        line(7, 7, 17, 7);
        if (glyph == StashiGlyph.torchOff) line(3, 3, 21, 21);
      case StashiGlyph.folder:
        path([
          3,
          7,
          3,
          4,
          10,
          4,
          12,
          7,
          21,
          7,
          21,
          20,
          3,
          20,
          3,
          7,
        ], close: true);
      case StashiGlyph.shieldBad:
        shield();
        line(9, 9, 15, 15);
        line(15, 9, 9, 15);
      case StashiGlyph.shieldWarning:
        shield();
        line(12, 8, 12, 13);
        dot(12, 16);
      case StashiGlyph.grid:
        for (final x in [3.0, 14.0]) {
          for (final y in [3.0, 14.0]) {
            rect(x, y, 7, 7, 1.5);
          }
        }
      case StashiGlyph.history:
        clock();
        path([3, 3, 3, 9, 8, 9]);
      case StashiGlyph.hourglass:
        path([
          6,
          3,
          18,
          3,
          18,
          7,
          6,
          17,
          6,
          21,
          18,
          21,
          18,
          17,
          6,
          7,
          6,
          3,
        ], close: true);
      case StashiGlyph.network:
        circle(12, 12, 3);
        for (final a in [0.0, math.pi * 2 / 3, math.pi * 4 / 3]) {
          final x = 12 + 8 * math.cos(a);
          final y = 12 + 8 * math.sin(a);
          line(12 + 3 * math.cos(a), 12 + 3 * math.sin(a), x, y);
          circle(x, y, 2);
        }
      case StashiGlyph.image:
        rect(3, 3, 18, 18, 3);
        circle(8, 8, 2);
        path([3, 18, 9, 12, 13, 16, 17, 12, 21, 16]);
      case StashiGlyph.share:
        path([8, 8, 12, 4, 16, 8]);
        line(12, 4, 12, 16);
        path([7, 11, 4, 11, 4, 21, 20, 21, 20, 11, 17, 11]);
      case StashiGlyph.key:
        circle(8, 8, 5);
        path([11.5, 11.5, 21, 21, 23, 19]);
        path([16, 16, 19, 13]);
      case StashiGlyph.globe:
        circle(12, 12, 9);
        canvas.drawOval(const Rect.fromLTWH(8, 3, 8, 18), p);
        line(3, 12, 21, 12);
      case StashiGlyph.sun:
        circle(12, 12, 4);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          line(
            12 + 7 * math.cos(a),
            12 + 7 * math.sin(a),
            12 + 9 * math.cos(a),
            12 + 9 * math.sin(a),
          );
        }
      case StashiGlyph.link:
        canvas.drawPath(
          Path()
            ..moveTo(10, 8)
            ..lineTo(14, 4)
            ..cubicTo(20, -2, 27, 6, 20, 12)
            ..lineTo(17, 15)
            ..moveTo(14, 16)
            ..lineTo(10, 20)
            ..cubicTo(4, 26, -3, 18, 4, 12)
            ..lineTo(7, 9),
          p,
        );
        line(8, 16, 16, 8);
      case StashiGlyph.unlock:
      case StashiGlyph.lockReset:
      case StashiGlyph.lock:
        rect(5, 10, 14, 11, 2);
        canvas.drawPath(
          Path()
            ..moveTo(8, 10)
            ..lineTo(8, 6)
            ..cubicTo(8, 1, 16, 1, 16, 6)
            ..lineTo(16, glyph == StashiGlyph.unlock ? 7 : 10),
          p,
        );
        dot(12, 15);
        line(12, 15, 12, 17);
        if (glyph == StashiGlyph.lockReset) {
          path([18, 3, 21, 3, 21, 6]);
        }
      case StashiGlyph.searchOff:
      case StashiGlyph.search:
        magnify();
        if (glyph == StashiGlyph.searchOff) line(4, 4, 17, 17);
      case StashiGlyph.merge:
        path([5, 21, 5, 16, 18, 3, 18, 9]);
        path([18, 3, 12, 3]);
        path([19, 21, 19, 16, 13, 10]);
      case StashiGlyph.more:
        for (final x in [5.0, 12.0, 19.0]) {
          dot(x, 12, 1.2);
        }
      case StashiGlyph.moreVertical:
        for (final y in [5.0, 12.0, 19.0]) {
          dot(12, y, 1.2);
        }
      case StashiGlyph.cameraOff:
      case StashiGlyph.camera:
        path([
          3,
          7,
          7,
          7,
          9,
          4,
          15,
          4,
          17,
          7,
          21,
          7,
          21,
          20,
          3,
          20,
          3,
          7,
        ], close: true);
        circle(12, 13, 4);
        if (glyph == StashiGlyph.cameraOff) line(3, 3, 21, 21);
      case StashiGlyph.external:
        path([10, 4, 4, 4, 4, 20, 20, 20, 20, 14]);
        path([14, 3, 21, 3, 21, 10]);
        line(21, 3, 10, 14);
      case StashiGlyph.palette:
        canvas.drawPath(
          Path()
            ..moveTo(12, 3)
            ..cubicTo(-1, 3, 0, 21, 11, 21)
            ..cubicTo(18, 21, 8, 14, 15, 15)
            ..cubicTo(25, 17, 25, 3, 12, 3),
          p,
        );
        dot(8, 8);
        dot(14, 6.5);
        dot(18, 10);
        dot(6, 13);
      case StashiGlyph.personAdd:
        circle(9, 7, 4);
        canvas.drawArc(
          const Rect.fromLTWH(2, 13, 14, 12),
          math.pi,
          math.pi,
          false,
          p,
        );
        line(19, 10, 19, 18);
        line(15, 14, 23, 14);
      case StashiGlyph.pin:
        rect(4, 3, 16, 18, 3);
        for (final y in [8.0, 12.0, 16.0]) {
          for (final x in [8.0, 12.0, 16.0]) {
            dot(x, y, .6);
          }
        }
      case StashiGlyph.power:
        canvas.drawArc(
          const Rect.fromLTWH(3, 3, 18, 18),
          -math.pi / 4,
          math.pi * 1.5,
          false,
          p,
        );
        line(12, 2, 12, 12);
      case StashiGlyph.pushPinFilled:
      case StashiGlyph.pushPin:
        if (glyph == StashiGlyph.pushPinFilled) p.style = PaintingStyle.fill;
        path([8, 3, 16, 3, 15, 10, 19, 14, 5, 14, 9, 10, 8, 3], close: true);
        p.style = PaintingStyle.stroke;
        line(12, 14, 12, 22);
      case StashiGlyph.qr:
        rect(3, 3, 6, 6, 1);
        rect(15, 3, 6, 6, 1);
        rect(3, 15, 6, 6, 1);
        path([15, 15, 18, 15, 18, 18, 21, 18, 21, 21, 15, 21, 15, 18]);
      case StashiGlyph.scan:
        path([3, 8, 3, 3, 8, 3]);
        path([16, 3, 21, 3, 21, 8]);
        path([21, 16, 21, 21, 16, 21]);
        path([8, 21, 3, 21, 3, 16]);
        line(6, 12, 18, 12);
      case StashiGlyph.refresh:
        refresh();
      case StashiGlyph.router:
        rect(3, 13, 18, 8, 2);
        line(7, 13, 7, 7);
        line(17, 13, 17, 7);
        dot(8, 17);
        dot(12, 17);
        canvas.drawArc(
          const Rect.fromLTWH(8, 2, 8, 8),
          math.pi * 1.15,
          math.pi * .7,
          false,
          p,
        );
      case StashiGlyph.save:
        path([3, 3, 17, 3, 21, 7, 21, 21, 3, 21, 3, 3], close: true);
        rect(7, 3, 9, 6, 1);
        rect(7, 14, 10, 7, 1);
      case StashiGlyph.shield:
        shield();
        path([8.5, 11.5, 11, 14, 16, 9]);
      case StashiGlyph.settings:
        final q = Path();
        for (var i = 0; i < 32; i++) {
          final a = i * math.pi / 16;
          final r = (i % 4 == 0 || i % 4 == 3) ? 9.5 : 7.5;
          final x = 12 + r * math.cos(a);
          final y = 12 + r * math.sin(a);
          if (i == 0) {
            q.moveTo(x, y);
          } else {
            q.lineTo(x, y);
          }
        }
        q.close();
        canvas.drawPath(q, p);
        circle(12, 12, 3);
      case StashiGlyph.button:
        rect(2, 7, 20, 10, 5);
        line(8, 12, 16, 12);
      case StashiGlyph.speed:
        canvas.drawArc(
          const Rect.fromLTWH(3, 4, 18, 18),
          math.pi,
          math.pi,
          false,
          p,
        );
        line(3, 13, 3, 18);
        line(21, 13, 21, 18);
        path([3, 18, 21, 18]);
        line(12, 14, 17, 8);
        dot(12, 14, 1);
      case StashiGlyph.starFilled:
      case StashiGlyph.star:
        final q = Path();
        for (var i = 0; i < 10; i++) {
          final a = -math.pi / 2 + i * math.pi / 5;
          final r = i.isEven ? 10.0 : 4.5;
          final x = 12 + r * math.cos(a);
          final y = 12 + r * math.sin(a);
          if (i == 0) {
            q.moveTo(x, y);
          } else {
            q.lineTo(x, y);
          }
        }
        q.close();
        if (glyph == StashiGlyph.starFilled) p.style = PaintingStyle.fill;
        canvas.drawPath(q, p);
      case StashiGlyph.syncOff:
      case StashiGlyph.sync:
        canvas
          ..drawArc(const Rect.fromLTWH(4, 4, 16, 16), -2.7, 2.3, false, p)
          ..drawArc(const Rect.fromLTWH(4, 4, 16, 16), .45, 2.3, false, p);
        path([17, 3, 21, 8, 15, 8]);
        path([7, 21, 3, 16, 9, 16]);
        if (glyph == StashiGlyph.syncOff) line(3, 3, 21, 21);
      case StashiGlyph.timerOff:
      case StashiGlyph.timer:
        clock();
        if (glyph == StashiGlyph.timerOff) line(3, 3, 21, 21);
      case StashiGlyph.language:
        path([2, 5, 14, 5]);
        line(8, 2, 8, 5);
        canvas.drawPath(
          Path()
            ..moveTo(12, 5)
            ..quadraticBezierTo(11, 12, 3, 16)
            ..moveTo(5, 8)
            ..quadraticBezierTo(8, 13, 13, 15),
          p,
        );
        path([13, 21, 17.5, 10, 22, 21]);
        line(15, 17, 20, 17);
      case StashiGlyph.eyeOff:
      case StashiGlyph.eye:
        eye();
        if (glyph == StashiGlyph.eyeOff) line(3, 3, 21, 21);
      case StashiGlyph.warning:
        path([12, 3, 22, 21, 2, 21, 12, 3], close: true);
        line(12, 9, 12, 14);
        dot(12, 17.5);
      case StashiGlyph.wifiOff:
        canvas
          ..drawArc(
            const Rect.fromLTWH(0, 4, 24, 24),
            -math.pi * .75,
            math.pi * .5,
            false,
            p,
          )
          ..drawArc(
            const Rect.fromLTWH(5, 9, 14, 14),
            -math.pi * .75,
            math.pi * .5,
            false,
            p,
          );
        dot(12, 19, 1.2);
        line(3, 3, 21, 21);
      case StashiGlyph.motion:
        circle(15, 9, 6);
        canvas
          ..drawArc(
            const Rect.fromLTWH(3, 8, 12, 12),
            0,
            math.pi * 1.5,
            false,
            p,
          )
          ..drawArc(
            const Rect.fromLTWH(0, 12, 10, 10),
            0,
            math.pi * 1.5,
            false,
            p,
          );
      case StashiGlyph.unknown:
        circle(12, 12, 9);
        canvas.drawPath(
          Path()
            ..moveTo(9, 8)
            ..cubicTo(9, 4, 17, 5, 15, 10)
            ..lineTo(12, 13),
          p,
        );
        dot(12, 17);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(StashiIconPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.mirror != mirror;
}
