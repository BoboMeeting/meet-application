import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_example/models/room_models.dart';
import 'package:livekit_example/pages/connection_check.dart';
import 'package:livekit_example/pages/create_room_page.dart';
import 'package:livekit_example/pages/login.dart';
import 'package:livekit_example/pages/localdev_check.dart';
import 'package:livekit_example/pages/room.dart';
import 'package:livekit_example/services/auth_service.dart';
import 'package:livekit_example/services/logger_service.dart' as log;
import 'package:livekit_example/services/room_service.dart';
import 'package:livekit_example/theme.dart';

const _tag = 'Workbench';

/// 登录后左侧导航的三个主标签。
enum _WorkbenchTab { meeting, family, settings }

/// 会议工作台（首页）：登录后展示当前用户的会议列表，可预约、加入。
///
/// 设计参考：产品设计/会议工作台.md
/// 调用接口：RoomEndpoints（GET /api/rooms/、POST /api/rooms/create、GET /api/rooms/{id}/join）
class MeetingWorkbenchPage extends StatefulWidget {
  const MeetingWorkbenchPage({super.key});

  @override
  State<MeetingWorkbenchPage> createState() => _MeetingWorkbenchPageState();
}

class _MeetingWorkbenchPageState extends State<MeetingWorkbenchPage> {
  List<RoomSummary> _rooms = [];
  bool _loading = true;
  String? _error;
  bool _showHistory = false;
  _WorkbenchTab _tab = _WorkbenchTab.meeting;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRooms());
  }

  Future<void> _loadRooms() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    log.LoggerService.info('刷新会议列表', name: _tag);
    try {
      final rooms = await RoomService.instance.listMyRooms();
      if (!mounted) return;
      log.LoggerService.info('加载完成，共 ${rooms.length} 个房间', name: _tag);
      setState(() {
        _rooms = rooms;
        _loading = false;
      });
    } on RoomApiException catch (e) {
      log.LoggerService.warning('加载房间列表失败(业务): ${e.message}', name: _tag);
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e, st) {
      log.LoggerService.error(
        '加载房间列表异常',
        name: _tag,
        error: e,
        stackTrace: st,
      );
      if (!mounted) return;
      setState(() {
        _error = '加载失败：$e';
        _loading = false;
      });
    }
  }

  List<RoomSummary> get _filtered =>
      _showHistory ? _rooms.where((r) => r.isHistory).toList() : _rooms.where((r) => !r.isHistory).toList();

  Future<void> _openCreatePage() async {
    final created = await Navigator.of(context).push<RoomSummary>(
      MaterialPageRoute(builder: (_) => const CreateRoomPage()),
    );
    if (created != null) {
      await _loadRooms();
    }
  }

  Future<void> _joinRoom(RoomSummary room) async {
    log.LoggerService.info(
      '用户点击加入会议 roomId=${room.id} title="${room.title}" status=${room.statusStr} locked=${room.locked}',
      name: _tag,
    );
    // 未开始的会议二次确认
    if (room.status == RoomStatus.scheduled || (room.status == RoomStatus.open && !room.isInProgress)) {
      final confirmed = await _confirm(
        title: '会议尚未开始',
        message: '会议尚未开始，是否现在进入？',
        confirmText: '进入会议',
      );
      if (confirmed != true) {
        log.LoggerService.info('用户取消加入  roomId=${room.id}', name: _tag);
        return;
      }
    }

    if (room.locked) {
      if (!mounted) return;
      log.LoggerService.warning('房间已锁定，拒绝加入  roomId=${room.id}', name: _tag);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('房间已锁定，无法加入')),
      );
      return;
    }

    final totalSw = Stopwatch()..start();
    try {
      // 入会第一步：调管理平台 → 获取调度服务地址 + RoomTicket
      final nickname = AuthService.instance.user?.nickname;
      log.LoggerService.info('[入会UI] Step1 → 请求管理平台 roomId=${room.id} nickname=$nickname', name: _tag);
      final joinStep1 = await RoomService.instance.joinRoom(room.id, nickname: nickname);

      // 入会第二步：调调度服务 → 用 JWT + Ticket 换取 LiveKit 参数
      log.LoggerService.info(
        '[入会UI] Step2 → 请求调度服务 scheduler=${joinStep1.schedulerUrl}',
        name: _tag,
      );
      final lkParams = await RoomService.instance.exchangeSchedulerJoin(
        schedulerUrl: joinStep1.schedulerUrl,
        roomTicket: joinStep1.roomTicket,
      );

      if (!mounted) return;
      totalSw.stop();
      log.LoggerService.info(
        '[入会UI] 两步骤完成 total=${totalSw.elapsedMilliseconds}ms  liveKitUrl=${lkParams.liveKitUrl}',
        name: _tag,
      );

      // 显示"连接中"loading，防止用户重复操作
      unawaited(showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _JoiningDialog(),
      ));


      Room? lkRoom;
      EventsListener<RoomEvent>? listener;
      try {
        log.LoggerService.info('[入会UI] 开始创建 Room 并连接 LiveKit', name: _tag);
        const cameraEncoding = VideoEncoding(
          maxBitrate: 5 * 1000 * 1000,
          maxFramerate: 30,
        );
        const screenEncoding = VideoEncoding(
          maxBitrate: 3 * 1000 * 1000,
          maxFramerate: 15,
        );

        lkRoom = Room(
          roomOptions: const RoomOptions(
            adaptiveStream: true,
            dynacast: true,
            defaultAudioPublishOptions: AudioPublishOptions(
              name: 'custom_audio_track_name',
            ),
            defaultCameraCaptureOptions: CameraCaptureOptions(
              maxFrameRate: 30,
              params: VideoParameters(dimensions: VideoDimensions(1280, 720)),
            ),
            defaultScreenShareCaptureOptions: ScreenShareCaptureOptions(
              useiOSBroadcastExtension: true,
              params: VideoParameters(
                dimensions: VideoDimensionsPresets.h1080_169,
              ),
            ),
            defaultVideoPublishOptions: VideoPublishOptions(
              simulcast: true,
              videoCodec: 'VP8',
              backupVideoCodec: BackupVideoCodec(enabled: true),
              videoEncoding: cameraEncoding,
              screenShareEncoding: screenEncoding,
            ),
          ),
        );
        listener = lkRoom.createListener();

        await lkRoom.prepareConnection(lkParams.liveKitUrl, lkParams.liveKitToken);
        log.LoggerService.info('[入会UI] prepareConnection 完成', name: _tag);

        await lkRoom.connect(
          lkParams.liveKitUrl,
          lkParams.liveKitToken,
          connectOptions: const ConnectOptions(autoSubscribe: true),
        );
        log.LoggerService.info(
          '[入会UI] room.connect 成功 roomName=${lkRoom.name} localParticipant=${lkRoom.localParticipant?.identity}',
          name: _tag,
        );
      } catch (e, st) {
        if (mounted) Navigator.of(context).pop(); // 关闭 loading
        log.LoggerService.error(
          '[入会UI] LiveKit 连接失败',
          name: _tag,
          error: e,
          stackTrace: st,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('连接会议失败：$e')));
        }
        return;
      }

      // 连接成功：关闭 loading，跳转 RoomPage（fastConnection=false，由 RoomPage 弹窗发布音视频）
      if (!mounted) {
        unawaited(lkRoom.disconnect());
        return;
      }
      Navigator.of(context).pop(); // 关闭 loading dialog

      log.LoggerService.info('[入会UI] 跳转 RoomPage (fastConnection=false)', name: _tag);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RoomPage(lkRoom!, listener!, fastConnection: false),
        ),
      );
      log.LoggerService.info('[入会UI] RoomPage 已返回', name: _tag);
    } on RoomApiException catch (e) {
      totalSw.stop();
      log.LoggerService.warning(
        '[入会UI] 业务异常 total=${totalSw.elapsedMilliseconds}ms  msg=${e.message}',
        name: _tag,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e, st) {
      totalSw.stop();
      log.LoggerService.error(
        '[入会UI] 未预期异常 total=${totalSw.elapsedMilliseconds}ms',
        name: _tag,
        error: e,
        stackTrace: st,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('入会失败：$e')));
    }
  }

  /// 主持人取消会议：二次确认 → 调接口 → 刷新列表。
  Future<void> _cancelRoom(RoomSummary room) async {
    log.LoggerService.info(
      '主持人点击取消会议 roomId=${room.id} title="${room.title}" status=${room.statusStr}',
      name: _tag,
    );
    final confirmed = await _confirm(
      title: '取消会议',
      message: room.isInProgress
          ? '会议「${room.title}」正在进行中，确定取消吗？\n取消后会议立即结束，所有成员将无法继续加入。'
          : '确定取消会议「${room.title}」吗？\n取消后所有成员将无法加入该会议。',
      confirmText: '取消会议',
      cancelText: '再想想',
      destructive: true,
    );
    if (confirmed != true) {
      log.LoggerService.info('用户放弃取消会议  roomId=${room.id}', name: _tag);
      return;
    }

    try {
      await RoomService.instance.cancelRoom(room.id);
      log.LoggerService.info('取消会议成功  roomId=${room.id}', name: _tag);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('会议已取消')),
      );
      await _loadRooms();
    } on RoomApiException catch (e) {
      log.LoggerService.warning('取消会议失败(业务) roomId=${room.id} msg=${e.message}', name: _tag);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e, st) {
      log.LoggerService.error(
        '取消会议异常  roomId=${room.id}',
        name: _tag,
        error: e,
        stackTrace: st,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('取消失败：$e')));
    }
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String confirmText,
    String cancelText = '取消',
    bool destructive = false,
  }) =>
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(cancelText),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: destructive
                  ? ElevatedButton.styleFrom(
                      backgroundColor: LKColors.destructiveDark,
                      foregroundColor: Colors.white,
                    )
                  : null,
              child: Text(confirmText),
            ),
          ],
        ),
      );

  Future<void> _logout() async {
    await AuthService.instance.logout();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
  }

  Future<void> _openDeviceSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const LocalDevCheckPage(),
      ),
    );
  }

  Future<void> _openConnectionCheck() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => const ConnectionCheckPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        // "预约会议" FAB 仅在"会议"标签且非历史视图时展示
        floatingActionButton: _tab == _WorkbenchTab.meeting && !_showHistory
            ? FloatingActionButton.extended(
                onPressed: _openCreatePage,
                backgroundColor: LKColors.primary,
                foregroundColor: Colors.white,
                icon: const Icon(Icons.add),
                label: const Text('预约会议'),
              )
            : null,
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Sidebar(
              selected: _tab,
              onSelect: (t) => setState(() => _tab = t),
              onLogout: () => unawaited(_logout()),
            ),
            Expanded(
              child: _buildTabPage(),
            ),
          ],
        ),
      );

  /// 按当前标签返回对应页面。
  Widget _buildTabPage() {
    switch (_tab) {
      case _WorkbenchTab.meeting:
        return _buildMeetingPage();
      case _WorkbenchTab.family:
        return _buildFamilyPage();
      case _WorkbenchTab.settings:
        return _buildSettingsPage();
    }
  }

  /// 会议页：页头（标题 + 进行中/历史切换 + 预约会议按钮）+ 会议列表。
  Widget _buildMeetingPage() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _pageHeader(
            title: '会议工作台',
            subtitle:
                '${_rooms.length} 场会议 · ${_rooms.where((r) => r.isInProgress).length} 场进行中',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SegToggle(
                  showHistory: _showHistory,
                  onChanged: (showHistory) =>
                      setState(() => _showHistory = showHistory),
                ),
                const SizedBox(width: 16),
                ElevatedButton.icon(
                  onPressed: _openCreatePage,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('预约会议'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    textStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadRooms,
              child: _buildBody(),
            ),
          ),
        ],
      );

  /// 家庭页：占位内容（待开发模块）。
  Widget _buildFamilyPage() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _pageHeader(title: '家庭', subtitle: '家庭空间 · 敬请期待'),
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.home_outlined,
                    size: 72,
                    color: LKColors.textSecondary.withValues(alpha: 0.4),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '家庭空间',
                    style: TextStyle(
                      fontSize: 15,
                      color: LKColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '该模块尚未开发，敬请期待',
                    style: TextStyle(
                      fontSize: 13,
                      color: LKColors.textSecondary.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );

  /// 设置页：账号 / 平台 / 调试分组 + 退出登录。
  Widget _buildSettingsPage() {
    final user = AuthService.instance.user;
    final baseUrl = AuthService.instance.baseUrl ?? '未配置';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pageHeader(title: '设置', subtitle: '账号与平台配置'),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _SettingsGroup(
                      title: '账号',
                      children: [
                        _SettingsRow(
                          icon: Icons.person_outline,
                          label: user?.nickname ?? '未登录',
                          trailing: const Text(
                            '已登录',
                            style: TextStyle(
                              fontSize: 12,
                              color: LKColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _SettingsGroup(
                      title: '平台',
                      children: [
                        _SettingsRow(
                          icon: Icons.link,
                          label: '管理平台地址',
                          trailing: Text(
                            baseUrl,
                            style: const TextStyle(
                              fontSize: 12,
                              color: LKColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _SettingsGroup(
                      title: '调试',
                      children: [
                        _SettingsRow(
                          icon: Icons.videocam_outlined,
                          label: '测试本地设备',
                          onTap: () => unawaited(_openDeviceSettings()),
                        ),
                        _SettingsRow(
                          icon: Icons.tv_outlined,
                          label: 'LiveKit 连接测试',
                          onTap: () => unawaited(_openConnectionCheck()),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: () => unawaited(_logout()),
                      icon: const Icon(Icons.logout, size: 18),
                      label: const Text('退出登录'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: LKColors.destructiveDark,
                        side: BorderSide(
                          color: LKColors.destructiveDark.withValues(alpha: 0.5),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 内容页通用页头：标题 + 副标题 + 可选右侧操作区。
  Widget _pageHeader({
    required String title,
    required String subtitle,
    Widget? trailing,
  }) =>
      Container(
        padding: const EdgeInsets.fromLTRB(28, 20, 28, 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: LKColors.border)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: LKColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      );

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return _ErrorView(message: _error!, onRetry: _loadRooms);
    }

    final list = _filtered;
    // 进行中强提醒横幅（仅非历史视图）
    final inProgress = _rooms.where((r) => r.isInProgress).toList();
    final showBanner = !_showHistory && inProgress.isNotEmpty;

    if (list.isEmpty) {
      return _EmptyState(
        isHistory: _showHistory,
        onCreate: _showHistory ? null : _openCreatePage,
      );
    }

    return ListView(
      // 即使内容不足也允许下拉刷新
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(28, 20, 28, 96),
      children: [
        if (showBanner) ...[
          _InProgressBanner(
            room: inProgress.first,
            onJoin: () => _joinRoom(inProgress.first),
          ),
          const SizedBox(height: 12),
        ],
        ...list.map((r) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _RoomCard(
                room: r,
                currentUserId: AuthService.instance.user?.id ?? '',
                onJoin: () => _joinRoom(r),
                onCancel: () => _cancelRoom(r),
              ),
            )),
      ],
    );
  }
}

/// 左侧导航：品牌区 + 三个主标签 + 底部用户入口。
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.selected,
    required this.onSelect,
    required this.onLogout,
  });

  final _WorkbenchTab selected;
  final ValueChanged<_WorkbenchTab> onSelect;
  final VoidCallback onLogout;

  @override
  Widget build(BuildContext context) {
    final nickname = AuthService.instance.user?.nickname ?? '未登录';
    final initial = nickname.isEmpty ? '?' : nickname.substring(0, 1);

    return Container(
      width: 212,
      decoration: const BoxDecoration(
        color: LKColors.cardDark,
        border: Border(right: BorderSide(color: LKColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 品牌区
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
            child: Row(
              children: [
                SvgPicture.asset(
                  'images/bobomeet_logo.svg',
                  width: 32,
                  height: 32,
                ),
                const SizedBox(width: 10),
                const Text(
                  'BoboMeet',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
              ],
            ),
          ),
          // 主标签：会议 / 家庭 / 设置
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                _NavItem(
                  icon: Icons.videocam_outlined,
                  label: '会议',
                  selected: selected == _WorkbenchTab.meeting,
                  onTap: () => onSelect(_WorkbenchTab.meeting),
                ),
                const SizedBox(height: 4),
                _NavItem(
                  icon: Icons.home_outlined,
                  label: '家庭',
                  selected: selected == _WorkbenchTab.family,
                  onTap: () => onSelect(_WorkbenchTab.family),
                ),
                const SizedBox(height: 4),
                _NavItem(
                  icon: Icons.settings_outlined,
                  label: '设置',
                  selected: selected == _WorkbenchTab.settings,
                  onTap: () => onSelect(_WorkbenchTab.settings),
                ),
              ],
            ),
          ),
          const Spacer(),
          // 底部用户入口（原右上角用户按钮移入此处）
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
            child: PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'logout') onLogout();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'logout', child: Text('退出登录')),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [LKColors.primary, LKColors.primaryBright],
                        ),
                      ),
                      child: Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            nickname,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 1),
                          const Text(
                            '● 在线',
                            style: TextStyle(
                              fontSize: 11,
                              color: LKColors.emerald400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.arrow_drop_down,
                      size: 20,
                      color: LKColors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 侧边栏导航项：选中态蓝色高亮 + 左侧指示条。
class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected
                  ? LKColors.primary.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                if (selected) ...[
                  Container(
                    width: 3,
                    height: 16,
                    decoration: BoxDecoration(
                      color: LKColors.primaryBright,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Icon(
                  icon,
                  size: 20,
                  color: selected
                      ? LKColors.primaryBright
                      : LKColors.textSecondary,
                ),
                const SizedBox(width: 12),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: selected
                        ? LKColors.textPrimary
                        : LKColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

/// 进行中 / 历史会议 分段切换。
class _SegToggle extends StatelessWidget {
  const _SegToggle({required this.showHistory, required this.onChanged});

  final bool showHistory;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: LKColors.surfaceAlt,
          border: Border.all(color: LKColors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _segButton(
              '进行中',
              selected: !showHistory,
              onTap: () => onChanged(false),
            ),
            _segButton(
              '历史会议',
              selected: showHistory,
              onTap: () => onChanged(true),
            ),
          ],
        ),
      );

  Widget _segButton(
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) =>
      InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? LKColors.primary.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color:
                  selected ? LKColors.textPrimary : LKColors.textSecondary,
            ),
          ),
        ),
      );
}

/// 设置页分组卡片：组标题 + 行列表。
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: LKColors.cardDark,
          border: Border.all(color: LKColors.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 12,
                  color: LKColors.textSecondary,
                ),
              ),
            ),
            ...children,
          ],
        ),
      );
}

/// 设置页单行：图标 + 文案 + 可选尾注 / 箭头。
class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.label,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: LKColors.border)),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: LKColors.textSecondary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(label, style: const TextStyle(fontSize: 14)),
              ),
              if (trailing != null) trailing!,
              if (onTap != null) ...[
                const SizedBox(width: 8),
                const Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: LKColors.textSecondary,
                ),
              ],
            ],
          ),
        ),
      );
}

/// 进行中横幅：列表顶部强提醒当前正有一场会议进行。
class _InProgressBanner extends StatelessWidget {
  const _InProgressBanner({required this.room, required this.onJoin});
  final RoomSummary room;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: LKColors.emerald400.withValues(alpha: 0.12),
          border: Border.all(color: LKColors.emerald400.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const _BreathingDot(color: LKColors.emerald400),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${room.title} 正在进行中',
                style: const TextStyle(color: LKColors.emerald400, fontWeight: FontWeight.w600),
              ),
            ),
            TextButton(
              onPressed: onJoin,
              child: const Text('加入'),
            ),
          ],
        ),
      );
}

/// 绿色呼吸灯动画点。
class _BreathingDot extends StatefulWidget {
  const _BreathingDot({required this.color});
  final Color color;

  @override
  State<_BreathingDot> createState() => _BreathingDotState();
}

class _BreathingDotState extends State<_BreathingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _ctrl,
        builder: (_, child) => Opacity(
          opacity: 0.4 + 0.6 * _ctrl.value,
          child: child,
        ),
        child: Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
          ),
        ),
      );
}

/// 会议卡片：状态徽章 + 主题/时间/主持人 + 加入/取消按钮。
class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.room,
    required this.currentUserId,
    required this.onJoin,
    required this.onCancel,
  });
  final RoomSummary room;
  final String currentUserId;
  final VoidCallback onJoin;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final badge = _statusBadge(room, now);
    final isHost = room.isHostBy(currentUserId);
    final timeFmt = DateFormat('HH:mm');
    final dateFmt = DateFormat('MM-dd');

    return Container(
      decoration: BoxDecoration(
        color: LKColors.surface,
        border: Border.all(color: LKColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onJoin,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: badge.color.withValues(alpha: 0.15),
                          border: Border.all(color: badge.color.withValues(alpha: 0.6)),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (room.isInProgress)
                              const Padding(
                                padding: EdgeInsets.only(right: 4),
                                child: _BreathingDot(color: LKColors.emerald400),
                              ),
                            Text(
                              badge.label,
                              style: TextStyle(color: badge.color, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${dateFmt.format(room.startTime)} ${timeFmt.format(room.startTime)} - ${timeFmt.format(room.endTime)}',
                        style: const TextStyle(color: LKColors.textSecondary, fontSize: 13),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    room.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const Icon(Icons.tag, size: 14, color: LKColors.textSecondary),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          room.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: LKColors.textSecondary, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        isHost ? Icons.star : Icons.person,
                        size: 14,
                        color: isHost ? LKColors.lkGreen : LKColors.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${room.hostNickname}${isHost ? '（我）' : ''}',
                        style: const TextStyle(color: LKColors.textSecondary, fontSize: 13),
                      ),
                      if (room.locked) ...[
                        const SizedBox(width: 12),
                        const Icon(Icons.lock, size: 13, color: LKColors.destructiveDark),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, color: LKColors.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: [
                if (room.maxParticipants > 0)
                  Text(
                    '上限 ${room.maxParticipants} 人',
                    style: const TextStyle(color: LKColors.textSecondary, fontSize: 12),
                  ),
                const Spacer(),
                // 仅主持人且会议未结束时可取消
                if (isHost && !room.isHistory) ...[
                  _CancelButton(onCancel: onCancel),
                  const SizedBox(width: 8),
                ],
                _JoinButton(room: room, onJoin: onJoin),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _JoinButton extends StatelessWidget {
  const _JoinButton({required this.room, required this.onJoin});
  final RoomSummary room;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    // 历史会议（已结束/已取消）不可加入
    if (room.isHistory) {
      return ElevatedButton.icon(
        onPressed: null,
        icon: const Icon(Icons.check, size: 16),
        label: const Text('已结束'),
        style: _compactButtonStyle(),
      );
    }
    return ElevatedButton.icon(
      onPressed: onJoin,
      icon: const Icon(Icons.login, size: 16),
      label: const Text('加入会议'),
      style: _compactButtonStyle(),
    );
  }
}

/// 取消会议按钮（仅主持人可见）：次级描边样式 + 危险色，弱化于主操作"加入会议"。
class _CancelButton extends StatelessWidget {
  const _CancelButton({required this.onCancel});
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: onCancel,
        icon: const Icon(Icons.event_busy, size: 16),
        label: const Text('取消会议'),
        style: OutlinedButton.styleFrom(
          foregroundColor: LKColors.destructiveDark,
          side: BorderSide(color: LKColors.destructiveDark.withValues(alpha: 0.6)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      );
}

/// 卡片内紧凑按钮样式：弱化高度与字号，避免压过卡片标题。
ButtonStyle _compactButtonStyle() => ElevatedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    );

/// 根据房间状态计算徽章文案与颜色。
_StatusBadge _statusBadge(RoomSummary r, DateTime now) {
  switch (r.status) {
    case RoomStatus.scheduled:
      // 已预约但距开始不足 15 分钟 → 即将开始
      if (r.isStartingSoon(now)) {
        return const _StatusBadge('即将开始', LKColors.amber400);
      }
      return _StatusBadge(r.statusStr.isEmpty ? '已预约' : r.statusStr, LKColors.primaryBright);
    case RoomStatus.open:
      if (r.isInProgress) {
        return const _StatusBadge('进行中', LKColors.emerald400);
      }
      if (r.isStartingSoon(now)) {
        return const _StatusBadge('即将开始', LKColors.amber400);
      }
      return _StatusBadge(r.statusStr.isEmpty ? '待开始' : r.statusStr, LKColors.textSecondary);
    case RoomStatus.closed:
      return const _StatusBadge('会议已结束', LKColors.textSecondary);
    case RoomStatus.cancelled:
      return const _StatusBadge('会议已取消', LKColors.destructiveDark);
  }
}

/// 状态徽章：文案 + 颜色。
class _StatusBadge {
  const _StatusBadge(this.label, this.color);
  final String label;
  final Color color;
}

/// 空状态。
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.isHistory, this.onCreate});
  final bool isHistory;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isHistory ? Icons.history : Icons.event_busy,
              size: 72,
              color: LKColors.textSecondary.withValues(alpha: 0.4),
            ),
            const SizedBox(height: 16),
            Text(
              isHistory ? '暂无历史会议' : '今天没有安排，休息一下吧',
              style: const TextStyle(color: LKColors.textSecondary, fontSize: 15),
            ),
            if (!isHistory && onCreate != null) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: onCreate,
                icon: const Icon(Icons.add),
                label: const Text('预约会议'),
              ),
            ],
          ],
        ),
      );
}

/// 连接会议中的 loading 对话框。
class _JoiningDialog extends StatelessWidget {
  const _JoiningDialog();

  @override
  Widget build(BuildContext context) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              SizedBox(width: 20),
              Text('正在连接会议...'),
            ],
          ),
        ),
      );
}

/// 错误视图。
class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 56, color: LKColors.destructiveDark),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      );
}
