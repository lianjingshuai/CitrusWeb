/*
macOS 构建（需在 macOS + Xcode 环境执行）：

  flutter pub get
  flutter build macos --release

产物：build/macos/Build/Products/Release/CitrusWeb.app
*/

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:window_manager/window_manager.dart';

const String _savedWindowLeftKey = 'window_left';
const String _savedWindowTopKey = 'window_top';
const String _savedWindowWidthKey = 'window_width';
const String _savedWindowHeightKey = 'window_height';
const double _minimumSavedWindowWidth = 320;
const double _minimumSavedWindowHeight = 240;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  final preferences = await SharedPreferences.getInstance();
  final savedWindowBounds = _readSavedWindowBounds(preferences);

  final windowOptions = WindowOptions(
    backgroundColor: Colors.transparent,
    size: savedWindowBounds?.size,
  );

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    if (savedWindowBounds != null) {
      await windowManager.setBounds(savedWindowBounds);
    }
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(MyApp(preferences: preferences));
}

Rect? _readSavedWindowBounds(SharedPreferences preferences) {
  final left = preferences.getDouble(_savedWindowLeftKey);
  final top = preferences.getDouble(_savedWindowTopKey);
  final width = preferences.getDouble(_savedWindowWidthKey);
  final height = preferences.getDouble(_savedWindowHeightKey);

  if (left == null || top == null || width == null || height == null) {
    return null;
  }

  if (width < _minimumSavedWindowWidth || height < _minimumSavedWindowHeight) {
    return null;
  }

  return Rect.fromLTWH(left, top, width, height);
}

class MyApp extends StatelessWidget {
  const MyApp({
    super.key,
    required this.preferences,
  });

  final SharedPreferences preferences;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Citrus Web',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF333333),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF333333),
        iconTheme: const IconThemeData(color: Color(0xFFE5E7EB)),
        useMaterial3: true,
      ),
      home: MyHomePage(preferences: preferences),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({
    super.key,
    required this.preferences,
  });

  final SharedPreferences preferences;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> with TrayListener, WindowListener {
  static const String _defaultUrl = 'about:blank';
  static const String _savedTabUrlsKey = 'browser_tab_urls';
  static const String _savedActiveTabIndexKey = 'browser_active_tab_index';
  static const String _savedWindowOpacityKey = 'window_opacity';
  static const String _savedAlwaysOnTopKey = 'window_always_on_top';
  static const String _savedMousePassthroughKey = 'window_mouse_passthrough';
  static const String _savedBookmarksKey = 'bookmarks_json';
  static const String _desktopSafariUserAgent = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) '
      'Version/17.0 Safari/605.1.15';

  late final TextEditingController _addressController;

  final List<_BrowserTab> _tabs = [];
  double _windowOpacity = 1;
  int _activeTabIndex = 0;
  int _nextTabId = 0;
  bool _isAlwaysOnTop = false;
  bool _isMousePassthrough = false;
  bool _isTemporarilyFullyTransparent = false;
  double? _opacityBeforeToggle;

  _BrowserTab get _activeTab => _tabs[_activeTabIndex];

  final List<_Bookmark> _bookmarks = [];

  String get _currentUrl => _activeTab.url;
  bool get _isCurrentPageBookmarked => _bookmarks.any((b) => b.url == _currentUrl);

  @override
  void initState() {
    super.initState();
    _loadBookmarks();
    _restoreTabs();
    _restoreWindowSettings();
    _addressController = TextEditingController(text: _activeTab.url);
    trayManager.addListener(this);
    windowManager.addListener(this);
    unawaited(_applyRestoredWindowSettings());
    unawaited(_setupTrayMenu());
    _setupHotkeyListener();
  }

  void _loadBookmarks() {
    final raw = widget.preferences.getStringList(_savedBookmarksKey);
    if (raw == null) return;
    _bookmarks.addAll(
      raw.map((s) {
        try {
          return _Bookmark.fromJson(s);
        } catch (_) {
          return null;
        }
      }).whereType<_Bookmark>(),
    );
  }

  Future<void> _saveBookmarks() async {
    await widget.preferences.setStringList(
      _savedBookmarksKey,
      _bookmarks.map((b) => b.toJson()).toList(growable: false),
    );
  }

  void _toggleBookmark() {
    setState(() {
      final existing = _bookmarks.indexWhere((b) => b.url == _currentUrl);
      if (existing >= 0) {
        _bookmarks.removeAt(existing);
      } else {
        _bookmarks.insert(0, _Bookmark(url: _currentUrl, title: _activeTab.title));
      }
    });
    unawaited(_saveBookmarks());
  }

  void _removeBookmark(int index) {
    setState(() => _bookmarks.removeAt(index));
    unawaited(_saveBookmarks());
  }

  void _restoreTabs() {
    final savedUrls = widget.preferences.getStringList(_savedTabUrlsKey);
    final urls = savedUrls?.map(Uri.tryParse).whereType<Uri>().where((uri) => uri.hasScheme).toList() ?? [];
    final restoredUrls = urls.isEmpty ? [Uri.parse(_defaultUrl)] : urls;

    _tabs.addAll(restoredUrls.map(_createTab));
    final savedActiveTabIndex = widget.preferences.getInt(_savedActiveTabIndexKey) ?? 0;
    _activeTabIndex = savedActiveTabIndex.clamp(0, _tabs.length - 1).toInt();
  }

  void _restoreWindowSettings() {
    _windowOpacity = (widget.preferences.getDouble(_savedWindowOpacityKey) ?? 1).clamp(0.0, 1.0).toDouble();
    _isAlwaysOnTop = widget.preferences.getBool(_savedAlwaysOnTopKey) ?? false;
    _isMousePassthrough = widget.preferences.getBool(_savedMousePassthroughKey) ?? false;
  }

  Future<void> _applyRestoredWindowSettings() async {
    await windowManager.setOpacity(_windowOpacity);
    await windowManager.setAlwaysOnTop(_isAlwaysOnTop);
    await windowManager.setIgnoreMouseEvents(
      _isMousePassthrough,
      forward: true,
    );
    await _updateTrayMenu();
  }

  void _saveSession() {
    if (_tabs.isEmpty) {
      return;
    }

    unawaited(
      widget.preferences.setStringList(
        _savedTabUrlsKey,
        _tabs.map((tab) => tab.url).toList(growable: false),
      ),
    );
    unawaited(
      widget.preferences.setInt(
        _savedActiveTabIndexKey,
        _activeTabIndex,
      ),
    );
  }

  void _saveWindowSettings() {
    unawaited(
      widget.preferences.setDouble(_savedWindowOpacityKey, _windowOpacity),
    );
    unawaited(
      widget.preferences.setBool(_savedAlwaysOnTopKey, _isAlwaysOnTop),
    );
    unawaited(
      widget.preferences.setBool(
        _savedMousePassthroughKey,
        _isMousePassthrough,
      ),
    );
  }

  Future<void> _saveWindowBounds() async {
    final bounds = await windowManager.getBounds();
    if (bounds.width < _minimumSavedWindowWidth || bounds.height < _minimumSavedWindowHeight) {
      return;
    }

    await Future.wait([
      widget.preferences.setDouble(_savedWindowLeftKey, bounds.left),
      widget.preferences.setDouble(_savedWindowTopKey, bounds.top),
      widget.preferences.setDouble(_savedWindowWidthKey, bounds.width),
      widget.preferences.setDouble(_savedWindowHeightKey, bounds.height),
    ]);
  }

  _BrowserTab _createTab(Uri initialUri) {
    final tab = _BrowserTab(
      id: _nextTabId++,
      url: initialUri.toString(),
      title: _titleFromUrl(initialUri.toString()),
    );

    tab.controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_desktopSafariUserAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri != null && _shouldUpgradeToHttps(uri)) {
              final upgradedUri = uri.replace(scheme: 'https');
              unawaited(tab.controller.loadRequest(upgradedUri));
              return NavigationDecision.prevent;
            }

            return NavigationDecision.navigate;
          },
          onProgress: (progress) {
            setState(() {
              final progressValue = progress / 100;
              tab.loadingProgress = progressValue >= 1 ? 0.98 : progressValue.clamp(0.08, 0.98);
            });
          },
          onPageStarted: (url) {
            tab.loadingRequestId++;
            setState(() {
              tab.loadingProgress = 0.08;
              tab.url = url;
              tab.title = _titleFromUrl(url);
              _syncAddressBarIfActive(tab);
            });
            _saveSession();
          },
          onPageFinished: (url) {
            final finishedRequestId = tab.loadingRequestId;
            setState(() {
              tab.loadingProgress = 1;
              tab.url = url;
              tab.title = _titleFromUrl(url);
              _syncAddressBarIfActive(tab);
            });
            _saveSession();
            Future<void>.delayed(const Duration(milliseconds: 350), () {
              if (!mounted || finishedRequestId != tab.loadingRequestId) {
                return;
              }

              setState(() {
                tab.loadingProgress = 0;
              });
            });
          },
        ),
      )
      ..loadRequest(initialUri);

    return tab;
  }

  @override
  void dispose() {
    _saveSession();
    _saveWindowSettings();
    unawaited(_saveWindowBounds());
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _loadFromAddressBar() async {
    final uri = _parseAddress(_addressController.text);
    final tab = _activeTab;
    tab.loadingRequestId++;
    setState(() {
      tab.loadingProgress = 0.08;
      tab.url = uri.toString();
      tab.title = _titleFromUrl(tab.url);
      _setAddressText(tab.url);
    });
    _saveSession();
    await tab.controller.loadRequest(uri);
  }

  Future<void> _goBack() async {
    final controller = _activeTab.controller;
    if (await controller.canGoBack()) {
      await controller.goBack();
    }
  }

  Future<void> _goForward() async {
    final controller = _activeTab.controller;
    if (await controller.canGoForward()) {
      await controller.goForward();
    }
  }

  void _addTab() {
    final tab = _createTab(Uri.parse(_defaultUrl));
    setState(() {
      _tabs.add(tab);
      _activeTabIndex = _tabs.length - 1;
      _setAddressText(tab.url);
    });
    _saveSession();
  }

  void _selectTab(int index) {
    if (index == _activeTabIndex || index < 0 || index >= _tabs.length) {
      return;
    }

    setState(() {
      _activeTabIndex = index;
      _setAddressText(_activeTab.url);
    });
    _saveSession();
  }

  void _closeTab(int index) {
    if (index < 0 || index >= _tabs.length) {
      return;
    }

    setState(() {
      if (_tabs.length == 1) {
        final replacementTab = _createTab(Uri.parse(_defaultUrl));
        _tabs
          ..clear()
          ..add(replacementTab);
        _activeTabIndex = 0;
      } else {
        _tabs.removeAt(index);
        if (_activeTabIndex > index) {
          _activeTabIndex--;
        } else if (_activeTabIndex >= _tabs.length) {
          _activeTabIndex = _tabs.length - 1;
        }
      }

      _setAddressText(_activeTab.url);
    });
    _saveSession();
  }

  Future<void> _setAlwaysOnTop(bool value) async {
    setState(() {
      _isAlwaysOnTop = value;
    });
    _saveWindowSettings();
    await windowManager.setAlwaysOnTop(value);
    await _updateTrayMenu();
  }

  Future<void> _setWindowOpacity(
    double value, {
    bool persist = true,
  }) async {
    final opacity = value.clamp(0.0, 1.0);
    setState(() {
      _windowOpacity = opacity;
      if (persist) {
        _isTemporarilyFullyTransparent = false;
        _opacityBeforeToggle = null;
      }
    });
    if (persist) {
      _saveWindowSettings();
    }
    await windowManager.setOpacity(opacity);
    await _updateTrayMenu();
  }

  Future<void> _toggleTemporaryTransparency() async {
    if (_isTemporarilyFullyTransparent) {
      final restoreOpacity = _opacityBeforeToggle ?? (widget.preferences.getDouble(_savedWindowOpacityKey) ?? 1);
      await _setWindowOpacity(restoreOpacity, persist: false);
      setState(() {
        _isTemporarilyFullyTransparent = false;
        _opacityBeforeToggle = null;
      });
      return;
    }

    setState(() {
      _opacityBeforeToggle = _windowOpacity;
      _isTemporarilyFullyTransparent = true;
    });
    await _setWindowOpacity(0, persist: false);
  }

  void _setupHotkeyListener() {
    const channel = MethodChannel('citrus_web/hotkey');
    channel.setMethodCallHandler((call) {
      switch (call.method) {
        case 'cmd_l_pressed':
          unawaited(_toggleTemporaryTransparency());
          break;
        case 'hotkey_ready':
          final isReady = call.arguments as bool? ?? false;
          if (!isReady) {
            _showAccessibilityAlert();
          }
          break;
      }
      return Future<void>.value();
    });
  }

  void _showAccessibilityAlert() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return AlertDialog(
          title: const Text('需要辅助功能权限'),
          content: const Text(
            'Command+L 快捷键需要在后台监听按键事件。\n\n'
            '请在「系统设置 > 隐私与安全性 > 辅助功能」中\n'
            '允许 Citrus Web 的访问权限，授权后即可正常使用。',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _setWindowOpacityFromTray(int percent) async {
    await _setWindowOpacity(percent / 100);
  }

  Future<void> _setMousePassthrough(bool value) async {
    setState(() {
      _isMousePassthrough = value;
    });
    _saveWindowSettings();
    await windowManager.setIgnoreMouseEvents(value, forward: true);
    await _updateTrayMenu();
  }

  Future<void> _enableMousePassthroughFromSettings(
    BuildContext dialogContext,
  ) async {
    Navigator.of(dialogContext).pop();
    await Future<void>.delayed(Duration.zero);
    await _setMousePassthrough(true);
  }

  Future<void> _setupTrayMenu() async {
    await trayManager.setIcon(
      'assets/icon.png',
      isTemplate: false,
    );
    await trayManager.setTitle('');
    await trayManager.setToolTip('Citrus Web');
    await _updateTrayMenu();
  }

  Future<void> _updateTrayMenu() async {
    final currentOpacityPercent = (_windowOpacity * 100).round();

    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem.checkbox(
            label: '鼠标穿透',
            checked: _isMousePassthrough,
            onClick: (_) {
              unawaited(_toggleMousePassthroughFromTray());
            },
          ),
          MenuItem.checkbox(
            label: '窗口置顶',
            checked: _isAlwaysOnTop,
            onClick: (_) {
              unawaited(_setAlwaysOnTop(!_isAlwaysOnTop));
            },
          ),
          MenuItem.separator(),
          MenuItem(
            label: '当前透明度：$currentOpacityPercent%',
            disabled: true,
          ),
          MenuItem.separator(),
          MenuItem.checkbox(
            label: '透明度 1%',
            checked: currentOpacityPercent == 1,
            onClick: (_) {
              unawaited(_setWindowOpacityFromTray(1));
            },
          ),
          MenuItem.checkbox(
            label: '透明度 5%',
            checked: currentOpacityPercent == 5,
            onClick: (_) {
              unawaited(_setWindowOpacityFromTray(5));
            },
          ),
          MenuItem.checkbox(
            label: '透明度 10%',
            checked: currentOpacityPercent == 10,
            onClick: (_) {
              unawaited(_setWindowOpacityFromTray(10));
            },
          ),
          MenuItem.checkbox(
            label: '透明度 15%',
            checked: currentOpacityPercent == 15,
            onClick: (_) {
              unawaited(_setWindowOpacityFromTray(15));
            },
          ),
          MenuItem.checkbox(
            label: '透明度 100%',
            checked: currentOpacityPercent == 100,
            onClick: (_) {
              unawaited(_setWindowOpacityFromTray(100));
            },
          ),
          MenuItem.separator(),
          MenuItem(
            label: '显示窗口',
            onClick: (_) {
              unawaited(_showWindowFromTray());
            },
          ),
          MenuItem(
            label: '退出',
            onClick: (_) {
              windowManager.destroy();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _toggleMousePassthroughFromTray() async {
    final shouldEnable = !_isMousePassthrough;
    await _setMousePassthrough(shouldEnable);
    if (!shouldEnable) {
      await _showWindowFromTray();
    }
  }

  Future<void> _showWindowFromTray() async {
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onTrayIconRightMouseDown() {
    unawaited(trayManager.popUpContextMenu());
  }

  @override
  void onWindowMoved() {
    unawaited(_saveWindowBounds());
  }

  @override
  void onWindowResized() {
    unawaited(_saveWindowBounds());
  }

  Future<void> _showWindowSettings(BuildContext context) async {
    var localAlwaysOnTop = _isAlwaysOnTop;
    var localOpacity = _windowOpacity;
    var localMousePassthrough = _isMousePassthrough;
    final opacityController = TextEditingController(text: (_windowOpacity * 100).round().toString());

    void applyOpacityInput(StateSetter setDialogState) {
      final percent = int.tryParse(opacityController.text.trim());
      final nextPercent = (percent ?? (localOpacity * 100).round()).clamp(0, 100);
      final nextOpacity = nextPercent / 100;
      setDialogState(() {
        localOpacity = nextOpacity;
        opacityController.text = nextPercent.toString();
        opacityController.selection = TextSelection.collapsed(offset: opacityController.text.length);
      });
      unawaited(_setWindowOpacity(nextOpacity));
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF2B2B2B),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              title: Row(
                children: [
                  const Icon(Icons.tune_rounded, size: 20, color: Color(0xFFCCCCCC)),
                  const SizedBox(width: 8),
                  const Text('窗口设置', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFFE0E0E0))),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(ctx).pop(),
                    child: Container(
                      width: 24, height: 24,
                      decoration: BoxDecoration(color: const Color(0xFF3A3A3A), borderRadius: BorderRadius.circular(6)),
                      child: const Icon(Icons.close_rounded, size: 14, color: Color(0xFF999999)),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 340,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _SettingGroup(
                    label: '窗口行为',
                    children: [
                      _SettingRow(
                        icon: Icons.vertical_align_top_rounded,
                        label: '窗口置顶',
                        subtitle: '始终显示在其他窗口上方',
                        trailing: Switch(
                          value: localAlwaysOnTop,
                          activeColor: const Color(0xFF4A90D9),
                          onChanged: (v) {
                            setDialogState(() => localAlwaysOnTop = v);
                            unawaited(_setAlwaysOnTop(v));
                          },
                        ),
                      ),
                      const _SettingDivider(),
                      _SettingRow(
                        icon: Icons.mouse_rounded,
                        label: '鼠标穿透',
                        subtitle: '开启后点击会穿透到下方窗口',
                        trailing: Switch(
                          value: localMousePassthrough,
                          activeColor: const Color(0xFF4A90D9),
                          onChanged: (v) {
                            if (v) {
                              unawaited(_enableMousePassthroughFromSettings(ctx));
                              return;
                            }
                            setDialogState(() => localMousePassthrough = false);
                            unawaited(_setMousePassthrough(false));
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _SettingGroup(
                    label: '窗口透明度',
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 4,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                                  activeTrackColor: const Color(0xFF4A90D9),
                                  inactiveTrackColor: const Color(0xFF3A3A3A),
                                  thumbColor: const Color(0xFF4A90D9),
                                  overlayColor: const Color(0x204A90D9),
                                ),
                                child: Slider(
                                  value: localOpacity,
                                  min: 0, max: 1, divisions: 100,
                                  label: '${(localOpacity * 100).round()}%',
                                  onChanged: (v) {
                                    setDialogState(() {
                                      localOpacity = v;
                                      opacityController.text = (v * 100).round().toString();
                                      opacityController.selection = TextSelection.collapsed(offset: opacityController.text.length);
                                    });
                                    unawaited(_setWindowOpacity(v));
                                  },
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 56,
                              child: TextField(
                                controller: opacityController,
                                keyboardType: TextInputType.number,
                                textAlign: TextAlign.center,
                                textInputAction: TextInputAction.done,
                                style: const TextStyle(fontSize: 13, color: Color(0xFFE0E0E0)),
                                cursorColor: const Color(0xFF4A90D9),
                                decoration: InputDecoration(
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                                  filled: true,
                                  fillColor: const Color(0xFF1C1C1C),
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF3A3A3A))),
                                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF3A3A3A))),
                                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF4A90D9))),
                                ),
                                onSubmitted: (_) => applyOpacityInput(setDialogState),
                                onEditingComplete: () => applyOpacityInput(setDialogState),
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Text('%', style: TextStyle(fontSize: 13, color: Color(0xFF999999))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
    opacityController.dispose();
  }

  Uri _parseAddress(String input) {
    final value = input.trim();
    if (value.isEmpty) {
      return Uri.parse(_activeTab.url);
    }

    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) {
      return uri;
    }

    if (value.contains('.') && !value.contains(' ')) {
      return Uri.parse('https://$value');
    }

    return Uri.https('www.google.com', '/search', {'q': value});
  }

  bool _shouldUpgradeToHttps(Uri uri) {
    return uri.scheme == 'http' && uri.host.endsWith('baidu.com');
  }

  void _setAddressText(String value) {
    _addressController.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  void _syncAddressBarIfActive(_BrowserTab tab) {
    if (_tabs.isNotEmpty && identical(tab, _activeTab)) {
      _setAddressText(tab.url);
    }
  }

  String _titleFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      return '新标签页';
    }

    return uri.host.replaceFirst(RegExp(r'^www\.'), '');
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Scaffold(
        appBar: _CustomMacosAppBar(
          tabs: _tabs,
          activeTabIndex: _activeTabIndex,
          addressController: _addressController,
          loadingProgress: _activeTab.loadingProgress,
          pageTitle: _activeTab.title,
          isBookmarked: _isCurrentPageBookmarked,
          bookmarks: _bookmarks,
          onBack: _goBack,
          onForward: _goForward,
          onRefresh: _activeTab.controller.reload,
          onSubmitted: (_) => _loadFromAddressBar(),
          onAddTab: _addTab,
          onSelectTab: _selectTab,
          onCloseTab: _closeTab,
          onToggleBookmark: _toggleBookmark,
          onNavigateToBookmark: (url) {
            _addressController.text = url;
            unawaited(_loadFromAddressBar());
          },
          onRemoveBookmark: _removeBookmark,
          onSettings: () => _showWindowSettings(context),
        ),
        body: IndexedStack(
          index: _activeTabIndex,
          children: [
            for (final tab in _tabs)
              WebViewWidget(
                key: ValueKey(tab.id),
                controller: tab.controller,
              ),
          ],
        ),
      ),
    );
  }
}

class _BrowserTab {
  _BrowserTab({
    required this.id,
    required this.url,
    required this.title,
  });

  final int id;
  late final WebViewController controller;
  String url;
  String title;
  double loadingProgress = 0;
  int loadingRequestId = 0;
}

class _Bookmark {
  _Bookmark({required this.url, required this.title});
  final String url;
  final String title;

  String toJson() => '$url|||$title';
  static _Bookmark fromJson(String s) {
    final parts = s.split('|||');
    return _Bookmark(url: parts[0], title: parts.length > 1 ? parts[1] : parts[0]);
  }
}

// ═════════════════════════════════════════════════════════
//  App Bar — Microsoft Edge 风格
//  ┌──────────────────────────────────────────────────────┐
//  │ ● ● ●  ┌ Tab1 ┐┌ Tab2 ┐┌ Tab3 ┐  [+]  ┄drag area┄ │  ← 标签行
//  │ ◀ ▶ ↻  ┌─────────────────────────────────┐  ☆  ⚙  │  ← 工具栏
//  │        │  🔒  搜索或输入网址         ✕   │         │
//  │        └─────────────────────────────────┘         │
//  └──────────────────────────────────────────────────────┘
// ═════════════════════════════════════════════════════════

class _CustomMacosAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _CustomMacosAppBar({
    required this.tabs,
    required this.activeTabIndex,
    required this.addressController,
    required this.loadingProgress,
    required this.pageTitle,
    required this.isBookmarked,
    required this.bookmarks,
    required this.onBack,
    required this.onForward,
    required this.onRefresh,
    required this.onSubmitted,
    required this.onAddTab,
    required this.onSelectTab,
    required this.onCloseTab,
    required this.onToggleBookmark,
    required this.onNavigateToBookmark,
    required this.onRemoveBookmark,
    required this.onSettings,
  });

  final List<_BrowserTab> tabs;
  final int activeTabIndex;
  final TextEditingController addressController;
  final double loadingProgress;
  final String pageTitle;
  final bool isBookmarked;
  final List<_Bookmark> bookmarks;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final VoidCallback onRefresh;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onAddTab;
  final ValueChanged<int> onSelectTab;
  final ValueChanged<int> onCloseTab;
  final VoidCallback onToggleBookmark;
  final ValueChanged<String> onNavigateToBookmark;
  final ValueChanged<int> onRemoveBookmark;
  final VoidCallback onSettings;

  static const double _tabRowH = 36;
  static const double _toolbarRowH = 41;
  static const double _height = _tabRowH + _toolbarRowH;

  static const Color _bg = Color(0xFF2B2B2B);
  static const Color _toolbarBg = Color(0xFF323232);
  static const Color _tabActiveBg = Color(0xFF323232);
  static const Color _tabInactiveBg = Color(0xFF252525);
  static const Color _addressBarBg = Color(0xFF1C1C1C);
  static const Color _textDim = Color(0xFF999999);
  static const Color _text = Color(0xFFE0E0E0);

  static const double _tabWidth = 170;
  static const double _tabSpacing = 0;

  @override
  Size get preferredSize => const Size.fromHeight(_height);

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _bg,
      elevation: 0,
      child: Column(
        children: [
          // ── Tab row ──
          Container(
            height: _tabRowH,
            color: _bg,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _WindowControls(),
                Expanded(child: _buildTabStrip()),
                _IconBtn(tooltip: '新建标签页', icon: Icons.add, size: 18, onPressed: onAddTab),
                const SizedBox(width: 6),
              ],
            ),
          ),

          // ── Toolbar row ──
          Container(
            height: _toolbarRowH,
            color: _toolbarBg,
            child: Row(
              children: [
                const SizedBox(width: 6),
                _IconBtn(tooltip: '后退', icon: Icons.arrow_back_ios_new_rounded, size: 16, onPressed: onBack),
                _IconBtn(tooltip: '前进', icon: Icons.arrow_forward_ios_rounded, size: 16, onPressed: onForward),
                _IconBtn(tooltip: '刷新', icon: Icons.refresh_rounded, size: 18, onPressed: onRefresh),
                const SizedBox(width: 8),
                Expanded(
                  child: _EdgeAddressBar(
                    controller: addressController,
                    loadingProgress: loadingProgress,
                    onSubmitted: onSubmitted,
                  ),
                ),
                const SizedBox(width: 6),
                _IconBtn(
                  tooltip: isBookmarked ? '取消收藏' : '添加到收藏夹',
                  icon: isBookmarked ? Icons.star_rounded : Icons.star_border_rounded,
                  size: 18,
                  onPressed: onToggleBookmark,
                ),
                const SizedBox(width: 2),
                _BookmarksBtn(bookmarks: bookmarks, onNavigate: onNavigateToBookmark, onRemove: onRemoveBookmark),
                const SizedBox(width: 2),
                _IconBtn(tooltip: '设置', icon: Icons.settings_rounded, size: 18, onPressed: onSettings),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabStrip() {
    if (tabs.isEmpty) return const DragToMoveArea(child: SizedBox.expand());

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalTabsWidth = tabs.length * _tabWidth;
        final maxTabArea = constraints.maxWidth - 32;
        final fits = totalTabsWidth <= maxTabArea;

        return Row(
          children: [
            SizedBox(
              width: fits ? totalTabsWidth : maxTabArea,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: tabs.length,
                separatorBuilder: (_, __) => const VerticalDivider(width: 1, color: Color(0xFF1A1A1A)),
                itemBuilder: (context, i) {
                  final tab = tabs[i];
                  final isActive = i == activeTabIndex;
                  return _EdgeTab(
                    title: tab.title,
                    isActive: isActive,
                    isLoading: tab.loadingProgress > 0,
                    onTap: () => onSelectTab(i),
                    onClose: () => onCloseTab(i),
                  );
                },
              ),
            ),
            const Expanded(child: DragToMoveArea(child: SizedBox.expand())),
          ],
        );
      },
    );
  }
}

// ── Edge-style tab ──

class _EdgeTab extends StatelessWidget {
  const _EdgeTab({required this.title, required this.isActive, required this.isLoading, required this.onTap, required this.onClose});

  final String title;
  final bool isActive;
  final bool isLoading;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _CustomMacosAppBar._tabWidth,
      child: Material(
        color: isActive ? _CustomMacosAppBar._tabActiveBg : _CustomMacosAppBar._tabInactiveBg,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 6),
            child: Row(
              children: [
                if (isLoading)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: _CustomMacosAppBar._textDim),
                  )
                else
                  const Icon(Icons.public_rounded, size: 14, color: Color(0xFF888888)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isActive ? _CustomMacosAppBar._text : _CustomMacosAppBar._textDim,
                      fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onClose,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close_rounded, size: 14, color: Color(0xFF777777)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Edge-style address bar (pill shape, dark inset) ──

class _EdgeAddressBar extends StatefulWidget {
  const _EdgeAddressBar({
    required this.controller,
    required this.loadingProgress,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final double loadingProgress;
  final ValueChanged<String> onSubmitted;

  @override
  State<_EdgeAddressBar> createState() => _EdgeAddressBarState();
}

class _EdgeAddressBarState extends State<_EdgeAddressBar> {
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode()..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = widget.loadingProgress;
    final hasText = widget.controller.text.isNotEmpty;
    final focused = _focusNode.hasFocus;

    return Container(
      height: 32,
      decoration: BoxDecoration(
        color: focused ? const Color(0xFF2B2B2B) : _CustomMacosAppBar._addressBarBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: focused ? const Color(0xFF4A90D9) : const Color(0xFF3A3A3A), width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (progress > 0 && progress < 1)
            Positioned(bottom: 0, left: 0, right: 0, child: Container(height: 2, color: const Color(0xFF4A90D9))),
          TextField(
            focusNode: _focusNode,
            controller: widget.controller,
            onSubmitted: widget.onSubmitted,
            textInputAction: TextInputAction.go,
            textAlignVertical: TextAlignVertical.center,
            style: const TextStyle(fontSize: 13, color: _CustomMacosAppBar._text),
            cursorColor: const Color(0xFF4A90D9),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12),
              hintText: '搜索或输入网址',
              hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF666666)),
              prefixIcon: const Icon(Icons.lock_rounded, size: 14, color: Color(0xFF888888)),
              prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 32),
              suffixIcon: focused && hasText
                  ? GestureDetector(
                      onTap: () {
                        widget.controller.clear();
                        widget.onSubmitted('');
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        width: 36, height: 32,
                        alignment: Alignment.center,
                        child: const Icon(Icons.close_rounded, size: 16, color: Color(0xFF888888)),
                      ),
                    )
                  : null,
              suffixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 32),
              border: InputBorder.none,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Window controls ──

class _WindowControls extends StatelessWidget {
  const _WindowControls();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 72,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _Dot(color: Color(0xFFFF5F57), onTap: _closeWindow),
          SizedBox(width: 8),
          _Dot(color: Color(0xFFFFBD2E), onTap: _minimizeWindow),
          SizedBox(width: 8),
          _Dot(color: Color(0xFF28C840), onTap: _toggleMaximizeWindow),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.onTap});
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(width: 12, height: 12, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    );
  }
}

void _closeWindow() => windowManager.destroy();
void _minimizeWindow() => windowManager.minimize();

Future<void> _toggleMaximizeWindow() async {
  if (await windowManager.isMaximized()) {
    await windowManager.unmaximize();
  } else {
    await windowManager.maximize();
  }
}

// ── Icon button ──

// ── Bookmarks popup button ──

class _BookmarksBtn extends StatelessWidget {
  const _BookmarksBtn({required this.bookmarks, required this.onNavigate, required this.onRemove});

  final List<_Bookmark> bookmarks;
  final ValueChanged<String> onNavigate;
  final ValueChanged<int> onRemove;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: '收藏夹',
      offset: const Offset(0, 34),
      padding: EdgeInsets.zero,
      icon: Icon(
        bookmarks.isNotEmpty ? Icons.bookmarks_rounded : Icons.bookmark_border_rounded,
        size: 18,
        color: bookmarks.isNotEmpty ? const Color(0xFF4A90D9) : const Color(0xFFCCCCCC),
      ),
      onSelected: (i) => onNavigate(bookmarks[i].url),
      itemBuilder: (context) {
        if (bookmarks.isEmpty) {
          return [
            const PopupMenuItem(value: -1, enabled: false, child: Text('暂无收藏', style: TextStyle(color: Color(0xFF666666)))),
          ];
        }
        return [
          for (var i = 0; i < bookmarks.length; i++)
            PopupMenuItem(
              value: i,
              child: Row(
                children: [
                  const Icon(Icons.star_rounded, size: 14, color: Color(0xFF4A90D9)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bookmarks[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      onRemove(i);
                      Navigator.of(context).pop();
                    },
                    child: const Icon(Icons.close_rounded, size: 14, color: Color(0xFF888888)),
                  ),
                ],
              ),
            ),
        ];
      },
    );
  }
}

// ── Settings dialog helpers ──

class _SettingGroup extends StatelessWidget {
  const _SettingGroup({required this.label, required this.children});
  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF777777), letterSpacing: 0.5)),
      ),
      Container(
        decoration: BoxDecoration(color: const Color(0xFF1E1E1E), borderRadius: BorderRadius.circular(8)),
        child: Column(children: children),
      ),
    ]);
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({required this.icon, required this.label, required this.subtitle, required this.trailing});
  final IconData icon;
  final String label;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF999999)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 13, color: Color(0xFFE0E0E0))),
              const SizedBox(height: 1),
              Text(subtitle, style: const TextStyle(fontSize: 11, color: Color(0xFF777777))),
            ]),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }
}

class _SettingDivider extends StatelessWidget {
  const _SettingDivider();
  @override
  Widget build(BuildContext context) => const Divider(height: 1, color: Color(0xFF2E2E2E));
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({required this.tooltip, required this.icon, required this.size, required this.onPressed});
  final String tooltip;
  final IconData icon;
  final double size;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 30,
      height: 30,
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        iconSize: size,
        onPressed: onPressed,
        icon: Icon(icon, color: onPressed == null ? const Color(0xFF555555) : const Color(0xFFCCCCCC)),
      ),
    );
  }
}
