import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'ark_app_config.dart';
import 'ark_tenant_scope.dart';
import 'designer_banner_carousel.dart';
import 'designer_banner_media.dart';
import 'product_details_page.dart';
import 'ads_slider_component.dart';
import 'customer_account_page.dart';
import 'checkout_page.dart';
import 'woo_store_api.dart';
import 'notification_service.dart';
import 'notification_inbox_page.dart';
import 'glowhit_designer_page.dart';
import 'designer_component_catalog.dart';
import 'designer_layout_contract.dart';
import 'designer_navigation_bar.dart';
import 'designer_app_bar.dart';
import 'designer_countdown.dart';
import 'search_page.dart';
import 'delivery_address_page.dart';

const storeUrl = ArkAppConfig.storeUrl;
const purple = Color(0xFF51408F);

Alignment _designerBackgroundAlignment(dynamic value) {
  switch ((value ?? 'center').toString().toLowerCase()) {
    case 'top_left': return Alignment.topLeft;
    case 'top_center': return Alignment.topCenter;
    case 'top_right': return Alignment.topRight;
    case 'center_left': return Alignment.centerLeft;
    case 'center_right': return Alignment.centerRight;
    case 'bottom_left': return Alignment.bottomLeft;
    case 'bottom_center': return Alignment.bottomCenter;
    case 'bottom_right': return Alignment.bottomRight;
    default: return Alignment.center;
  }
}
BoxFit _designerBackgroundFit(dynamic value) {
  switch ((value ?? 'cover').toString().toLowerCase()) {
    case 'contain': return BoxFit.contain;
    case 'fill': return BoxFit.fill;
    case 'fit_width': return BoxFit.fitWidth;
    case 'fit_height': return BoxFit.fitHeight;
    default: return BoxFit.cover;
  }
}
TextStyle _designerFontStyle(String family, TextStyle base) {
  try {
    return GoogleFonts.getFont(family, textStyle: base);
  } catch (_) {
    return base.copyWith(fontFamily: family);
  }
}

Future<http.Response> request(Uri uri, {String method = 'GET', Map<String, String>? headers, String? body}) async {
  const waits = [Duration(milliseconds: 350), Duration(milliseconds: 900), Duration(milliseconds: 1600)];
  SocketException? dnsError;
  for (var i = 0; i < waits.length; i++) {
    final client = http.Client();
    try {
      final req = http.Request(method, uri);
      req.headers.addAll(headers ?? const {'Accept': 'application/json'});
      if (body != null) {
        req.headers['Content-Type'] = 'application/json';
        req.body = body;
      }
      final response = await client.send(req).timeout(const Duration(seconds: 20));
      return await http.Response.fromStream(response).timeout(const Duration(seconds: 20));
    } on SocketException catch (e) {
      final m = e.message.toLowerCase();
      final dns = m.contains('failed host lookup') || m.contains('no address associated') || m.contains('name or service not known');
      if (!dns) rethrow;
      dnsError = e;
      if (i < waits.length - 1) await Future<void>.delayed(waits[i]);
    } finally {
      client.close();
    }
  }
  var diagnosis = 'DNS lookup failed';
  try {
    final addresses = await InternetAddress.lookup(uri.host).timeout(const Duration(seconds: 4));
    if (addresses.isNotEmpty) diagnosis = 'DNS resolved to ${addresses.map((e) => e.address).join(', ')}';
  } on SocketException catch (e) {
    diagnosis = 'DNS still failing: ${e.message}';
  } on TimeoutException {
    diagnosis = 'DNS lookup timed out';
  }
  throw Exception('Cannot resolve ${uri.host}. ${diagnosis}. Check phone Private DNS / network DNS and hosting DNS. ${dnsError?.message ?? ''}');
}

/// Resolves legacy Banner layout metadata after WordPress normalizes
/// Banner Grid/List/Scroll/Slider sections to the shared ARK Live Slider type.
/// Older published JSON may contain only type=ark_live_slider + layout_variant.
String normalizeDesignerBannerLayoutType(Map<String, dynamic> config) {
  final rawType = (config['designer_component_type'] ?? config['type'] ?? '')
      .toString().toLowerCase();
  final variant = (config['layout_variant'] ?? '').toString().toLowerCase();
  if ((rawType == 'ark_live_slider' || rawType == 'banner_slider') &&
      const ['grid', 'list', 'scroll', 'slider'].contains(variant)) {
    return 'banner_$variant';
  }
  return rawType;
}

class StoreApi {
  static Uri products({String order = 'date', String search = '', bool sale = false, int page = 1}) {
    final params = <String, String>{
      'page': page.toString(),
      'per_page': '40',
      'orderby': order,
      'order': 'desc',
      'catalog_visibility': 'visible',
      '_fields': 'id,name,slug,permalink,description,short_description,images,prices,on_sale,is_featured,average_rating,review_count,categories,tags,stock_status,date_created,total_sales',
    };
    if (search.trim().isNotEmpty) params['search'] = search.trim();
    if (sale) params['on_sale'] = 'true';
    return ArkTenantScope.storeUri('wp-json/wc/store/v1/products', query: params);
  }
  static Future<List<Map<String, dynamic>>> getProducts({String order = 'date', String search = '', bool sale = false}) async {
    final r = await request(products(order: order, search: search, sale: sale));
    if (r.statusCode != 200) throw Exception('WooCommerce HTTP ${r.statusCode}: ${r.body}');
    final value = jsonDecode(r.body);
    if (value is! List) throw Exception('Unexpected WooCommerce response');
    return value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
  static Future<String> login(String username, String password) async {
    final base = Uri.parse('${ArkAppConfig.normalizedStoreUrl}/');
    final credentials = {'username': username.trim(), 'email': username.trim(), 'email_or_username': username.trim(), 'password': password};

    Future<http.Response> postRoute(String route) async {
      final body = jsonEncode(credentials);
      final canonical = await request(
        base.resolve('wp-json/ark-native/v1/$route'),
        method: 'POST',
        body: body,
      );
      if (canonical.statusCode != 404 && canonical.statusCode != 405) return canonical;

      // Some WordPress hosts disable pretty REST rewrites while still exposing
      // the REST API. Retry the exact route through rest_route before reporting
      // a false "No route was found" login error.
      final fallback = base.replace(
        path: '/',
        queryParameters: {'rest_route': '/ark-native/v1/$route'},
      );
      return request(fallback, method: 'POST', body: body);
    }

    var r = await postRoute('auth/login');
    if (r.statusCode == 404 || r.statusCode == 405) {
      r = await postRoute('customer/login');
    }
    dynamic data;
    try { data = jsonDecode(r.body); } catch (_) { throw Exception('Login returned an invalid server response (HTTP ${r.statusCode}).'); }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      final message = data is Map ? (data['message'] ?? data['error'] ?? r.body) : r.body;
      throw Exception('Login failed (${r.statusCode}): $message');
    }
    if (data is! Map) {
      throw Exception('The store did not return a valid customer session.');
    }
    final session = data['session'];
    final token = (data['token'] ?? (session is Map ? session['token'] : null) ?? '').toString();
    if (token.isEmpty) {
      throw Exception('The store did not return a valid customer token.');
    }
    return token;
  }
}

class _SplashStartupData {
  const _SplashStartupData({required this.config, required this.imageBytes});
  final Map<String, dynamic> config;
  final Uint8List? imageBytes;
}

Future<_SplashStartupData> _loadSplashStartupData({bool fetchRemote = true}) async {
  Map<String, dynamic> cachedConfig = const {};
  Uint8List? cachedBytes;
  String cachedUrl = '';
  String cachedVersion = '';
  try {
    final prefs = await SharedPreferences.getInstance();
    final rawConfig = prefs.getString(ArkTenantScope.key('published_splash_config'));
    if (rawConfig != null && rawConfig.isNotEmpty) {
      final decoded = jsonDecode(rawConfig);
      if (decoded is Map) {
        cachedConfig = Map<String, dynamic>.from(decoded);
        cachedUrl = (cachedConfig['image_url'] ?? '').toString().trim();
        cachedVersion = (cachedConfig['version'] ?? '').toString();
      }
    }
    final cachedPath = prefs.getString(ArkTenantScope.key('published_splash_image_path'));
    if (cachedPath != null && cachedPath.isNotEmpty) {
      final file = File(cachedPath);
      if (await file.exists()) cachedBytes = await file.readAsBytes();
    }

    if (!fetchRemote) {
      return _SplashStartupData(
        config: cachedConfig,
        imageBytes: cachedConfig['enabled'] == true ? cachedBytes : null,
      );
    }

    final configResponse = await http.get(
      ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-designer/v1/config').replace(queryParameters: {'glowhit_refresh': DateTime.now().millisecondsSinceEpoch.toString()})),
      headers: const {'Accept': 'application/json', 'Cache-Control': 'no-cache'},
    ).timeout(const Duration(seconds: 5));

    if (configResponse.statusCode == 200) {
      final payload = jsonDecode(configResponse.body);
      if (payload is Map) {
        final root = Map<String, dynamic>.from(payload);
        dynamic rawSplash = root['splash'];
        if (rawSplash is! Map && root['published_config'] is Map) {
          rawSplash = (root['published_config'] as Map)['splash'];
        }
        if (rawSplash is! Map && root['config'] is Map) {
          rawSplash = (root['config'] as Map)['splash'];
        }
        if (rawSplash is Map) {
          final remote = Map<String, dynamic>.from(rawSplash);
          final config = <String, dynamic>{
            'enabled': remote['enabled'] != false,
            'image_url': (remote['image_url'] ?? '').toString().trim(),
            'attachment_id': remote['attachment_id'] ?? 0,
            'duration_seconds': (((remote['duration_ms'] as num?)?.toInt() ?? 3000) / 1000).round().clamp(1, 15),
            'fit': remote['fit'] ?? 'contain',
            'image_scale': remote['image_scale'] ?? 1,
            'background_color': remote['background'] ?? '#FFFFFF',
            'version': root['version'] ?? root['updated_at'] ?? '',
          };
          final imageUrl = (config['image_url'] ?? '').toString().trim();
          if (config['enabled'] != true || imageUrl.isEmpty) {
            await prefs.setString(ArkTenantScope.key('published_splash_config'), jsonEncode(config));
            return _SplashStartupData(config: config, imageBytes: null);
          }
          if (imageUrl == cachedUrl &&
              (config['version'] ?? '').toString() == cachedVersion &&
              cachedBytes != null && cachedBytes.isNotEmpty) {
            await prefs.setString(ArkTenantScope.key('published_splash_config'), jsonEncode(config));
            return _SplashStartupData(config: config, imageBytes: cachedBytes);
          }
          try {
            final imageResponse = await http.get(Uri.parse(imageUrl))
                .timeout(const Duration(seconds: 9));
            if (imageResponse.statusCode == 200 && imageResponse.bodyBytes.isNotEmpty) {
              final directory = await getApplicationSupportDirectory();
              await directory.create(recursive: true);
              final file = File('${directory.path}/glowhit-published-splash.bin');
              await file.writeAsBytes(imageResponse.bodyBytes, flush: true);
              await prefs.setString(ArkTenantScope.key('published_splash_image_path'), file.path);
              await prefs.setString(ArkTenantScope.key('published_splash_config'), jsonEncode(config));
              return _SplashStartupData(config: config, imageBytes: imageResponse.bodyBytes);
            }
          } catch (_) {
            // Keep the last successfully downloaded image for offline/failed updates.
          }
          if (cachedBytes != null && cachedBytes.isNotEmpty) {
            return _SplashStartupData(config: cachedConfig, imageBytes: cachedBytes);
          }
        }
      }
    }
  } catch (_) {
    // An unavailable network/cache must never prevent the store from opening.
  }
  if (cachedConfig['enabled'] == true && cachedBytes != null && cachedBytes.isNotEmpty) {
    return _SplashStartupData(config: cachedConfig, imageBytes: cachedBytes);
  }
  return const _SplashStartupData(config: {}, imageBytes: null);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Hide system bars before the first Flutter frame to avoid a black status
  // strip flashing between Android's neutral launch window and the uploaded
  // full-screen splash image.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  // Read only the local cache before runApp. Never hold the first Flutter
  // frame while waiting for WordPress or a remote image download.
  final splash = await _loadSplashStartupData(fetchRemote: false);
  runApp(GlowHitApp(
    initialSplashConfig: splash.config,
    initialSplashBytes: splash.imageBytes,
  ));
}

class SplashLaunchScreen extends StatefulWidget {
  const SplashLaunchScreen({
    super.key,
    required this.config,
    required this.imageBytes,
    required this.child,
  });
  final Map<String, dynamic> config;
  final Uint8List? imageBytes;
  final Widget child;

  @override
  State<SplashLaunchScreen> createState() => _SplashLaunchScreenState();
}

class _SplashLaunchScreenState extends State<SplashLaunchScreen> {
  bool _showSplash = true;
  bool _durationStarted = false;
  Timer? _timer;
  Uint8List? _imageBytes;
  late Map<String, dynamic> _config;

  @override
  void initState() {
    super.initState();
    _config = Map<String, dynamic>.from(widget.config);
    _imageBytes = widget.imageBytes;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (_imageBytes == null || _imageBytes!.isEmpty) {
      // Do not keep customers on a slow image download. A late response may
      // refresh the cache for the next launch, but must not reopen this screen.
      _timer = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _showSplash = false);
      });
    }
    _refreshPublishedSplash();
  }

  Color get _background => DesignerAppBarConfig.color(
    (_config['background_color'] ?? '#FFFFFF').toString(),
  );

  void _startDuration() {
    if (_durationStarted || !mounted) return;
    _durationStarted = true;
    _timer?.cancel();
    final seconds = ((_config['duration_seconds'] as num?)?.toInt() ?? 3)
        .clamp(1, 15).toInt();
    _timer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _showSplash = false);
    });
  }

  Future<void> _refreshPublishedSplash() async {
    try {
      final latest = await _loadSplashStartupData();
      if (!mounted || !_showSplash) return;
      if (latest.config['enabled'] == true &&
          latest.imageBytes != null && latest.imageBytes!.isNotEmpty) {
        setState(() {
          _config = Map<String, dynamic>.from(latest.config);
          _imageBytes = latest.imageBytes;
        });
      } else if (_imageBytes == null || _imageBytes!.isEmpty) {
        // No uploaded image is selected: show no substitute logo and proceed
        // directly to the actual app after the short startup hand-off.
        _timer ??= Timer(const Duration(milliseconds: 650), () {
          if (mounted) setState(() => _showSplash = false);
        });
      } else if (latest.config['enabled'] == false) {
        _timer?.cancel();
        setState(() => _showSplash = false);
      }
    } catch (_) {
      if (!mounted) return;
      if (_imageBytes == null || _imageBytes!.isEmpty) {
        _timer ??= Timer(const Duration(milliseconds: 900), () {
          if (mounted) setState(() => _showSplash = false);
        });
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_showSplash) return widget.child;
    final fitName = (_config['fit'] ?? 'contain').toString();
    final fit = fitName == 'cover'
        ? BoxFit.cover
        : fitName == 'fill' ? BoxFit.fill : BoxFit.contain;
    final scale = ((_config['image_scale'] as num?)?.toDouble() ?? 1)
        .clamp(.25, 2.0).toDouble();
    final bytes = _imageBytes;
    return SizedBox.expand(
      child: ColoredBox(
        color: _background,
        child: bytes == null || bytes.isEmpty
            // Never substitute a built-in GlowHit logo. Only the image
            // selected and published in Designer → App Settings is allowed
            // to appear as the branded splash.
            ? const SizedBox.expand()
            : Image.memory(
                bytes,
                cacheWidth: (MediaQuery.sizeOf(context).width *
                        MediaQuery.devicePixelRatioOf(context))
                    .round().clamp(320, 2048).toInt(),
                fit: fit,
                width: double.infinity,
                height: double.infinity,
                gaplessPlayback: true,
                frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                  if (frame != null || wasSynchronouslyLoaded) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) _startDuration();
                    });
                  }
                  return Transform.scale(scale: scale, child: child);
                },
                errorBuilder: (_, __, ___) => ColoredBox(color: _background),
              ),
      ),
    );
  }
}

class SessionGate extends StatefulWidget {
  const SessionGate({super.key});
  @override State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  String? token;
  @override void initState() {
    super.initState();
    _restoreLocalSession();
  }

  Future<void> _restoreLocalSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await ArkTenantScope.migrateLegacy(prefs);
      final saved = prefs.getString(ArkTenantScope.key('customer_session'));
      if (mounted && saved != null && saved.isNotEmpty) {
        setState(() => token = saved);
      }
    } catch (_) {
      // A missing preferences store must not prevent the Home page from opening.
    }
  }

  @override
  Widget build(BuildContext context) => StoreHome(initialToken: token);
}

class LoginLandingPage extends StatelessWidget {
  const LoginLandingPage({super.key, required this.onLogin});
  final ValueChanged<String> onLogin;
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${ArkAppConfig.appName} Account')),
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Padding(padding: const EdgeInsets.all(20), child: Card(
        child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.shopping_bag_rounded, size: 54, color: purple),
          const SizedBox(height: 14),
          Text('Welcome to ${ArkAppConfig.appName}', textAlign: TextAlign.center, style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Sign in to continue shopping', textAlign: TextAlign.center),
          const SizedBox(height: 18),
          // AccountPanel contains a scrollable form; constrain it inside this
          // landing card so its ListView receives a finite height and paints.
          SizedBox(
            height: 340,
            child: AccountPanel(token: null, onLogin: onLogin, onLogout: () {}, onRecentViewed: () {}),
          ),
        ])),
      )),
    )),
  );
}


class GlowHitApp extends StatelessWidget {
  const GlowHitApp({
    super.key,
    required this.initialSplashConfig,
    required this.initialSplashBytes,
  });
  final Map<String, dynamic> initialSplashConfig;
  final Uint8List? initialSplashBytes;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '${ArkAppConfig.appName} Shopping',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: purple), scaffoldBackgroundColor: const Color(0xFFF7F6FA)),
    home: SplashLaunchScreen(
      config: initialSplashConfig,
      imageBytes: initialSplashBytes,
      child: const SessionGate(),
    ),
  );
}


/// Collapses the top App Bar row and keeps only Search + Delivery Address pinned.
class _GlowHitPinnedSearchAddressHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _GlowHitPinnedSearchAddressHeaderDelegate({
    required this.minHeight,
    required this.maxHeight,
    required this.backgroundColor,
    required this.childBuilder,
  });

  final double minHeight;
  final double maxHeight;
  final Color backgroundColor;
  final Widget Function(double collapseProgress) childBuilder;

  @override
  double get minExtent => minHeight;

  @override
  double get maxExtent => maxHeight < minHeight ? minHeight : maxHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final range = maxExtent - minExtent;
    final progress = range <= 0
        ? 1.0
        : (shrinkOffset / range).clamp(0.0, 1.0).toDouble();
    final currentHeight = maxExtent - (range * progress);
    return ColoredBox(
      color: backgroundColor,
      child: ClipRect(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: currentHeight,
            width: double.infinity,
            child: childBuilder(progress),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _GlowHitPinnedSearchAddressHeaderDelegate oldDelegate) =>
      minHeight != oldDelegate.minHeight ||
      maxHeight != oldDelegate.maxHeight ||
      backgroundColor != oldDelegate.backgroundColor ||
      childBuilder != oldDelegate.childBuilder;
}

/// Home uses the configurable Designer app bar inside the scroll view.
/// Never add a second native "Shopping" toolbar above it.
bool shouldShowDefaultStoreAppBar(int tab) => tab != 0;

class StoreHome extends StatefulWidget {
  const StoreHome({super.key, this.initialToken});
  final String? initialToken;
  @override State<StoreHome> createState() => _StoreHomeState();
}

class _StoreHomeState extends State<StoreHome> {
  int tab = 0;
  int selectedNavigationIndex = 0;
  bool loading = false;
  String? error;
  String search = '';
  String deliveryAddressLabel = 'Deliver to your address';
  Map<String, dynamic> selectedDeliveryAddress = {};
  List<Map<String, dynamic>> products = [];
  List<Map<String, dynamic>> wishlist = [];
  List<Map<String, dynamic>> storeCategories = [];
  Map<String, dynamic> designerConfig = {};
  bool designerConfigLoading = false;
  bool _designerAdminVerified = false;
  bool _designerAdminCheckComplete = false;
  DateTime? _designerAdminVerifiedAt;
  final Map<String, Future<Map<String, dynamic>>> _sliderFutures = {};
  final Map<String, Future<Map<String, dynamic>>> _adsSliderFutures = {};
  final Map<String, Timer> _componentCountdownTimers = {};
  final WooStoreApi woo = WooStoreApi();
  Map<String, dynamic> liveCart = {};
  bool cartBusy = false;
  final searchController = TextEditingController();
  final FocusNode searchFocusNode = FocusNode();
  String? customerToken;
  late final GlowHitPushService push;
  int notificationCount = 0;
  @override
  void didUpdateWidget(covariant StoreHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialToken != widget.initialToken) {
      customerToken = widget.initialToken;
      woo.setAccountToken(customerToken);
      if (customerToken != null && customerToken!.isNotEmpty) {
        push.register(customerJwt: customerToken);
        _checkDesignerAdminAccess(force: true);
      }
      unawaited(_refreshCart());
      unawaited(_loadSelectedDeliveryAddress());
      unawaited(_refreshNotificationCount());
    }
  }

  @override void initState() {
    super.initState();
    searchFocusNode.addListener(_handleSearchFocusChange);
    customerToken = widget.initialToken;
    woo.setAccountToken(customerToken);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _checkDesignerAdminAccess(force: true);
    push = GlowHitPushService(onTap: _handleNotificationLink, onForeground: _refreshNotificationCount);
    push.initialize(customerJwt: customerToken).then((_) => _refreshNotificationCount());
    load();
    _loadDesignerConfig();
    _loadStoreCategories();
    _refreshCart();
    _loadSelectedDeliveryAddress();
  }
  Future<void> _loadSelectedDeliveryAddress() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(ArkTenantScope.accountKey('selected_delivery_address', customerToken));
      if (raw == null || raw.isEmpty) {
        if (mounted) setState(() { selectedDeliveryAddress = {}; deliveryAddressLabel = 'Deliver to your address'; });
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final address = Map<String, dynamic>.from(decoded);
      selectedDeliveryAddress = address;
      final house = [address['address_1'], address['address_2']]
          .where((v) => v != null && v.toString().trim().isNotEmpty)
          .map((v) => v.toString().trim()).join(', ');
      final city = (address['city'] ?? '').toString().trim();
      final pin = (address['postcode'] ?? '').toString().trim();
      final locality = [house, city].where((v) => v.isNotEmpty).join(', ');
      final display = locality.isEmpty && pin.isEmpty
          ? 'Deliver to your address'
          : 'Deliver to ' + (locality.isEmpty ? 'your address' : locality) + (pin.isEmpty ? '' : '\nPIN ' + pin);
      if (mounted) setState(() => deliveryAddressLabel = display);
    } catch (_) {}
  }
  Future<void> _refreshNotificationCount({bool markSeen = false}) async {
    try {
      final items = await push.loadInbox();
      final prefs = await SharedPreferences.getInstance();
      final latestId = items.fold<int>(0, (latest, item) {
        final id = int.tryParse((item['id'] ?? '').toString()) ?? 0;
        return id > latest ? id : latest;
      });
      final seenKey = ArkTenantScope.accountKey('notifications_seen_through_id', customerToken);
      final seenId = prefs.getInt(seenKey) ?? 0;
      if (markSeen && latestId > seenId) await prefs.setInt(seenKey, latestId);
      if (mounted) setState(() => notificationCount = markSeen ? 0 : items.where((item) {
        final id = int.tryParse((item['id'] ?? '').toString()) ?? 0;
        return id > seenId;
      }).length);
    } catch (_) {}
  }
  Future<void> _openNotifications() async {
    await _refreshNotificationCount(markSeen: true);
    final link = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => NotificationInboxPage(
      service: push,
      appBar: _buildConfiguredAppBar('notifications'),
      floatingActionButton: _buildDesignerFloatingAction('notifications'),
    )));
    await _refreshNotificationCount();
    if (link != null && link.isNotEmpty) await _handleNotificationLink(link);
  }
  Future<void> _handleNotificationLink(String? link) async {
    if (!mounted || link == null || link.isEmpty) return;
    final uri = Uri.tryParse(link);
    if (uri == null) return;
    if (uri.scheme == 'ark' && uri.host == 'notifications') {
      await _openNotifications();
      return;
    }
    if (uri.scheme == 'ark' && (uri.host == 'orders' || uri.host == 'order')) {
      if (customerToken == null) { setState(() => tab = 4); return; }
      if (uri.pathSegments.isNotEmpty) {
        final id = uri.pathSegments.first;
        try {
          final data = await ArkCustomerApi(customerToken!).request('customer/orders/' + id);
          final order = data is Map && data['order'] is Map ? data['order'] : data;
          if (order is Map && mounted) {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => OrderDetailPage(token: customerToken!, order: Map<String, dynamic>.from(order))));
          }
        } catch (_) { if (mounted) setState(() => tab = 4); }
      } else {
        if (mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: customerToken!, section: 'My Orders', appBar: _buildConfiguredAppBar('orders'))));
      }
      return;
    }
    if (uri.scheme == 'ark' && uri.host == 'product' && uri.pathSegments.isNotEmpty) {
      try {
        final response = await request(ArkTenantScope.storeUri('wp-json/wc/store/v1/products/' + uri.pathSegments.first));
        if (response.statusCode == 200) {
          final product = jsonDecode(response.body);
          if (product is Map && mounted) {
            final p = Map<String, dynamic>.from(product);
            await Navigator.push(context, MaterialPageRoute(builder: (_) => ProductDetailsPage(product: p, onAddToCart: () => _addToCart(p), onBuyNow: () => _buyNow(p), isWishlisted: wishlist.any((e) => e['id'] == p['id']), onWishlist: () => setState(() { wishlist.any((e) => e['id'] == p['id']) ? wishlist.removeWhere((e) => e['id'] == p['id']) : wishlist.add(p); }), appBar: _buildConfiguredAppBar('product'), floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), loadNativeProductData: woo.getNativeProductData, onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed)));
          }
        }
      } catch (_) {}
      return;
    }
    if (uri.scheme == 'ark' && uri.host == 'category') {
      if (mounted) setState(() => tab = 1);
      return;
    }
    if (uri.scheme == 'ark' && uri.host == 'page' && uri.pathSegments.isNotEmpty) {
      final pageId = int.tryParse(uri.pathSegments.first);
      if (pageId == null || pageId < 1) return;
      try {
        final response = await request(ArkTenantScope.storeUri('wp-json/wp/v2/pages/$pageId', query: {'_fields':'link,status'}));
        if (response.statusCode == 200) {
          final page = jsonDecode(response.body);
          final link = page is Map && page['status'] == 'publish' ? (page['link'] ?? '').toString() : '';
          final target = Uri.tryParse(link);
          if (target != null && (target.scheme == 'https' || target.scheme == 'http')) {
            await launchUrl(target, mode: LaunchMode.externalApplication);
          }
        }
      } catch (_) {}
      return;
    }
    if (uri.scheme == 'https' || uri.scheme == 'http') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
      return;
    }
    // Handle supported external app schemes selected in the WordPress composer.
    if (uri.scheme.isNotEmpty && uri.scheme != 'ark') {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openDesignerChildLink(Map<String, dynamic> child) async {
    final linkType = (child['link_type'] ?? 'in_app').toString();
    final value = (child['link_value'] ?? child['link'] ?? '').toString().trim();
    if (value.isEmpty) return;
    if (linkType == 'chrome') {
      final uri = Uri.tryParse(value);
      if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }
    if (value.startsWith('page:')) {
      final page = value.substring(5).trim().toLowerCase();
      final nextTab = switch (page) {
        'home' => 0,
        'categories' => 1,
        'wishlist' => 2,
        'cart' => 3,
        'account' || 'orders' => 4,
        _ => -1,
      };
      if (nextTab >= 0 && mounted) setState(() => tab = nextTab);
      if (page == 'orders' && customerToken != null && mounted) {
        await Navigator.push(context, MaterialPageRoute(
          builder: (_) => CustomerSectionPage(token: customerToken!, section: 'My Orders'),
        ));
      } else if (nextTab < 0 && page.startsWith('custom_') && mounted) {
        // Child destination and other in-app links share the same tenant-scoped
        // custom page renderer as App Bar actions.
        await _openCustomDesignerPage(page);
      }
      return;
    }
    if (value.startsWith('product:')) {
      await _handleNotificationLink('ark://product/' + value.substring(8));
      return;
    }
    if (value.startsWith('category:')) {
      if (mounted) setState(() => tab = 1);
      return;
    }
    await _handleNotificationLink(value);
  }

  void _handleSearchFocusChange() { if (mounted) setState(() {}); }

  @override void dispose() { for (final timer in _componentCountdownTimers.values) { timer.cancel(); } _componentCountdownTimers.clear(); searchFocusNode.removeListener(_handleSearchFocusChange); searchController.dispose(); searchFocusNode.dispose(); super.dispose(); }

  bool _isNestedAppBarPage(String pageKey) => !const ['home','search','categories','wishlist','cart','account'].contains(pageKey);

  Future<bool> _checkDesignerAdminAccess({bool force = false}) async {
    final checkedAt = _designerAdminVerifiedAt;
    if (!force && _designerAdminCheckComplete && checkedAt != null && DateTime.now().difference(checkedAt) < const Duration(minutes: 2)) {
      return _designerAdminVerified;
    }
    final token = customerToken;
    if (token == null || token.isEmpty) {
      _designerAdminCheckComplete = true;
      _designerAdminVerified = false;
      _designerAdminVerifiedAt = DateTime.now();
      return false;
    }
    var allowed = false;
    try {
      // This endpoint is protected server-side by the WordPress manage_options
      // capability; a customer JWT alone cannot grant Designer access.
      final response = await ArkCustomerApi(token).request('designer/config');
      allowed = response is Map && response['pages'] is Map;
    } catch (_) {
      allowed = false;
    }
    _designerAdminCheckComplete = true;
    _designerAdminVerified = allowed;
    _designerAdminVerifiedAt = DateTime.now();
    if (mounted) setState(() {});
    return allowed;
  }

  Future<void> _openAppBarMenu([String pageKey = 'home']) async {
    // Never wait for a network role check before presenting the drawer. The
    // admin capability is warmed on app start and refreshed in the background.
    final checkedAt = _designerAdminVerifiedAt;
    final freshAdminCheck = _designerAdminCheckComplete && checkedAt != null && DateTime.now().difference(checkedAt) < const Duration(minutes: 2);
    final canManageDesigner = freshAdminCheck && _designerAdminVerified;
    if (!freshAdminCheck) _checkDesignerAdminAccess(force: true);
    if (!mounted) return;
    final raw = designerConfig['app_bar'] is Map ? Map<String,dynamic>.from(designerConfig['app_bar'] as Map) : <String,dynamic>{};
    final config = DesignerAppBarConfig(json: raw);
    final menuItems = config.menuItems.map((item)=>Map<String,dynamic>.from(item)).toList();
    final hasDesigner = menuItems.any((item)=>(item['link_value']??'').toString()=='ark_designer' || (item['link_value']??'').toString()=='designer');
    if (canManageDesigner && !hasDesigner) {
      menuItems.add({'id':'ark-designer','title':'ARK Designer','link_type':'deep_link','link_value':'ark_designer','leading_icon_family':'Material','leading_icon':'design_services','visible':true,'admin_only':true});
    }
    final visibleMenuItems = menuItems.where((item) {
      final target = (item['link_value'] ?? '').toString();
      final isDesigner = target == 'ark_designer' || target == 'designer';
      return item['visible'] != false &&
          (canManageDesigner || (item['admin_only'] != true && !isDesigner));
    }).toList();
    final choice = await showModalBottomSheet<Map<String,dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final screenHeight = MediaQuery.sizeOf(ctx).height;
        return SafeArea(
          child: Container(
            constraints: BoxConstraints(maxHeight: screenHeight * .9),
            decoration: const BoxDecoration(
              color: Color(0xFFFFFBFF),
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  margin: const EdgeInsets.only(top: 11, bottom: 8),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 16, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Explore ${ArkAppConfig.appName}', style: TextStyle(
                              fontSize: 19, fontWeight: FontWeight.w800,
                              color: Color(0xFF252131),
                            )),
                            SizedBox(height: 2),
                            Text('Shop and manage your account', style: TextStyle(
                              fontSize: 12, color: Color(0xFF777181),
                            )),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close menu',
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                if (config.menuHeaderImageUrl.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: ColoredBox(
                        color: const Color(0xFFF5F2FA),
                        child: SizedBox(
                          width: double.infinity,
                          height: (screenHeight * .19).clamp(110.0, 190.0),
                          child: Image.network(
                            config.menuHeaderImageUrl,
                            width: double.infinity,
                            cacheWidth: (MediaQuery.sizeOf(ctx).width *
                                    MediaQuery.devicePixelRatioOf(ctx))
                                .round().clamp(320, 1600).toInt(),
                            fit: BoxFit.contain,
                            alignment: Alignment.center,
                            gaplessPlayback: true,
                            filterQuality: FilterQuality.medium,
                            errorBuilder: (_, __, ___) => const Center(
                              child: Icon(Icons.image_not_supported_outlined, color: Colors.black38),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(14, 2, 14, 20),
                    itemCount: visibleMenuItems.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 7),
                    itemBuilder: (context, index) {
                      final item = visibleMenuItems[index];
                      return Material(
                        color: const Color(0xFFF7F5FA),
                        borderRadius: BorderRadius.circular(15),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(15),
                          onTap: () => Navigator.pop(ctx, item),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                            child: Row(
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFECE5F7),
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  child: _menuLeadingIcon(item),
                                ),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Text(
                                    (item['title'] ?? 'Menu item').toString(),
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF292536),
                                    ),
                                  ),
                                ),
                                const Icon(Icons.arrow_forward_ios_rounded,
                                  size: 16, color: Color(0xFF6A529B)),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || choice == null) return;
    final target = (choice['link_value'] ?? '').toString();
    if (target == 'designer' || target == 'ark_designer') { await _openDesigner(); return; }
    if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
    await _openAppBarCustomAction({
      'label':choice['title']??'Menu item',
      'link_type':choice['link_type']??'page',
      'link_value':target,
    });
  }

  Widget _menuLeadingIcon(Map<String,dynamic> item) {
    final icon=DesignerNavIcons.icon((item['leading_icon_family']??'Material').toString(),(item['leading_icon']??'home_outlined').toString(),color:const Color(0xFF51408F),size:22);
    final style=(item['leading_icon_style']??'plain').toString();
    if(style=='circle') return CircleAvatar(backgroundColor:const Color(0xFFEDE7F8),child:icon);
    if(style=='tile') return Container(width:42,height:42,alignment:Alignment.center,decoration:BoxDecoration(color:const Color(0xFFEDE7F8),borderRadius:BorderRadius.circular(12)),child:icon);
    return icon;
  }

  Future<void> _openCustomDesignerPage(String pageKey) async {
    var rawPages = designerConfig['pages'];
    var rawPage = rawPages is Map ? rawPages[pageKey] : null;
    if (rawPage is! Map) {
      await _loadDesignerConfig();
      rawPages = designerConfig['pages'];
      rawPage = rawPages is Map ? rawPages[pageKey] : null;
    }
    if (rawPage is! Map || !mounted) return;
    final page = Map<String, dynamic>.from(rawPage);
    final sections = page['sections'] is List
        ? (page['sections'] as List)
            .whereType<Map>()
            .where((section) => section['visible'] != false && section['enabled'] != false)
            .map((section) => Map<String, dynamic>.from(section))
            .toList(growable: false)
        : <Map<String, dynamic>>[];
    final background = page['background'] is Map
        ? Map<String, dynamic>.from(page['background'] as Map)
        : <String, dynamic>{};
    final theme = page['theme'] is Map
        ? Map<String, dynamic>.from(page['theme'] as Map)
        : <String, dynamic>{};
    final bgColor = (background['color'] ?? page['background_color'] ?? theme['background'] ?? '').toString();
    final bgImage = (background['image_url'] ?? page['background_image_url'] ?? '').toString();
    final bgVideo = (background['video_url'] ?? page['background_video_url'] ?? '').toString();
    final description = (page['description'] ?? '').toString();
    await Navigator.of(context).push(MaterialPageRoute(
      settings: RouteSettings(name: '/designer/$pageKey'),
      builder: (_) => Scaffold(
        backgroundColor: bgColor.startsWith('#') ? _safeColor(bgColor) : null,
        appBar: _buildConfiguredAppBar(pageKey),
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (bgVideo.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: DesignerBannerMedia(
                    url: bgVideo,
                    mediaType: 'video',
                    fit: 'cover',
                    autoplay: true,
                    loop: true,
                  ),
                ),
              ),
            if (bgImage.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: Image.network(
                    bgImage,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ListView(
              key: PageStorageKey<String>('designer-page-$pageKey'),
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                if (description.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text(
                      description,
                      style: TextStyle(
                        color: bgImage.isNotEmpty || bgVideo.isNotEmpty
                            ? Colors.white
                            : null,
                      ),
                    ),
                  ),
                ...sections.map((section) => _designerSection(section, pageKey: pageKey)),
              ],
            ),
          ],
        ),
        floatingActionButton: _buildDesignerFloatingAction(pageKey),
        bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
      ),
    ));
  }

  Future<void> _openAppBarCustomAction(Map<String, dynamic> action) async {
    final type = (action['link_type'] ?? 'page').toString();
    final target = (action['link_value'] ?? '').toString().trim();
    if (target.isEmpty) return;
    if (type == 'url') {
      final uri = Uri.tryParse(target);
      if (uri != null && const ['http','https'].contains(uri.scheme.toLowerCase()) && uri.host.isNotEmpty) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }
    if (type == 'deep_link') { await _handleNotificationLink(target); return; }
    if (type == 'page' && target.startsWith('custom_')) {
      await _openCustomDesignerPage(target);
      return;
    }
    switch (target.toLowerCase()) {
      case 'home': setState(() => tab = 0); break;
      case 'search': await _openSearchPage(); break;
      case 'categories': setState(() => tab = 1); break;
      case 'wishlist': setState(() => tab = 2); break;
      case 'cart': setState(() => tab = 3); break;
      case 'account': setState(() => tab = 4); break;
      case 'orders':
        if (customerToken != null) await Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: customerToken!, section: 'My Orders', appBar: _buildConfiguredAppBar('orders'))));
        else setState(() => tab = 4);
        break;
      case 'notifications': await _openNotifications(); break;
      case 'product':
        if(products.isNotEmpty) {
          final p=products.first;
          await Navigator.push(context,MaterialPageRoute(builder:(_)=>ProductDetailsPage(product:p,onAddToCart:()=>_addToCart(p),onBuyNow:()=>_buyNow(p),isWishlisted:wishlist.any((e)=>e['id']==p['id']),onWishlist:()=>setState((){wishlist.any((e)=>e['id']==p['id'])?wishlist.removeWhere((e)=>e['id']==p['id']):wishlist.add(p);}),appBar:_buildConfiguredAppBar('product'),floatingActionButton:_buildDesignerFloatingAction('product'),designerSections:_publishedProductSections(),loadNativeProductData:woo.getNativeProductData,onPromoProductTap:_openAdsProduct,loadProductAdsFeed:_loadProductAdsFeed)));
        }
        break;
      default:
        await _openNavigationItem(DesignerNavigationItem(id:'appbar-$target',label:(action['label']??'Action').toString(),link:'page',linkValue:'page:$target'),selectedNavigationIndex);
    }
  }

  Future<void> load({String order = 'date', bool sale = false}) async {
    setState(() { loading = true; error = null; });
    try {
      final items = await StoreApi.getProducts(order: order, search: search, sale: sale);
      if (mounted) setState(() { products = items; loading = false; });
    } catch (e) {
      if (mounted) setState(() { error = e.toString().replaceFirst('Exception: ', ''); loading = false; });
    }
  }
  int get cartCount => (liveCart['items'] as List? ?? []).whereType<Map>().fold(0, (n, item) => n + ((item['quantity'] as num?)?.toInt() ?? 0));
  Future<void> _refreshCart() async {
    try { final value = await woo.getCart(); if (mounted) setState(() => liveCart = value); }
    catch (e) { if (mounted) setState(() => error = 'Cart: ' + e.toString().replaceFirst('Exception: ', '')); }
  }
  Future<bool> _addToCart(Map<String,dynamic> product) async {
    final id = (product['id'] as num?)?.toInt();
    if (id == null) return false;
    setState(() => cartBusy = true);
    try { final value = await woo.addItem(id); if (mounted) { setState(() => liveCart = value); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Added to cart'))); } return true; }
    catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')))); return false; }
    finally { if (mounted) setState(() => cartBusy = false); }
  }
  Future<void> _openCheckout() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => WooCheckoutPage(api: woo, customerToken: customerToken)));
    await _refreshCart();
    await _loadSelectedDeliveryAddress();
  }
  Widget _cartPage() {
    final items = (liveCart['items'] as List? ?? []).whereType<Map>().toList();
    final totals = liveCart['totals'];
    String total = '';
    if (totals is Map) { final raw = int.tryParse('${totals['total_price'] ?? '0'}') ?? 0; final digits = (totals['currency_minor_unit'] as num?)?.toInt() ?? 2; total = '${totals['currency_symbol'] ?? '₹'}${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}'; }
    if (cartBusy) return const Center(child: CircularProgressIndicator());
    if (items.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.shopping_bag_outlined, size: 54), const SizedBox(height: 12), const Text('Your cart is empty'), TextButton(onPressed: _refreshCart, child: const Text('Refresh cart'))]));
    return Column(children: [Expanded(child: ListView.builder(itemCount: items.length, itemBuilder: (_, i) { final item = items[i]; final imgs = item['images'] as List? ?? []; final src = imgs.isNotEmpty && imgs.first is Map ? (imgs.first['thumbnail'] ?? imgs.first['src'] ?? '').toString() : ''; final line = item['totals'] is Map ? item['totals'] as Map : const {}; final raw = int.tryParse('${line['line_total'] ?? '0'}') ?? 0; final digits = (line['currency_minor_unit'] as num?)?.toInt() ?? 2; final currency = (line['currency_symbol'] ?? '₹').toString(); final amount = '$currency${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}'; return ListTile(leading: SizedBox(width: 56, child: src.isEmpty ? const Icon(Icons.image) : Image.network(src, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.image))), title: Text((item['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis), subtitle: Text('Qty: ${item['quantity'] ?? 1}  •  $amount'), trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async { try { final updated = await woo.removeItem((item['key'] ?? '').toString()); if (mounted) setState(() => liveCart = updated); } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()))); } })); })), Padding(padding: const EdgeInsets.all(16), child: Column(children: [Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Cart total', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)), Text(total, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold))]), const SizedBox(height: 12), SizedBox(width: double.infinity, child: FilledButton(onPressed: _openCheckout, child: const Text('PROCEED TO CHECKOUT')))]))]);
  }
  String price(Map p) {
    final prices = p['prices'];
    if (prices is Map) {
      final raw = int.tryParse('${prices['price'] ?? ''}') ?? 0;
      final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
      return '${prices['currency_symbol'] ?? '₹'}${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}';
    }
    return '';
  }
  String imageUrl(Map p) {
    final images = p['images'];
    if (images is List && images.isNotEmpty && images.first is Map) return (images.first['thumbnail'] ?? images.first['src'] ?? '').toString();
    return '';
  }
  Future<void> _buyNow(Map<String, dynamic> product) async {
    await _addToCart(product);
    if (mounted) await _openCheckout();
  }
  Future<void> _rememberRecentlyViewed(Map<String, dynamic> product) async {
    final id = (product['id'] ?? '').toString();
    if (id.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(ArkTenantScope.accountKey('recent_viewed', customerToken)) ?? [];
    final saved = <Map<String, dynamic>>[];
    for (final entry in raw) {
      try {
        final value = jsonDecode(entry);
        if (value is Map && (value['id'] ?? '').toString() != id) saved.add(Map<String, dynamic>.from(value));
      } catch (_) {}
    }
    final images = product['images'] is List ? (product['images'] as List).take(3).toList() : [];
    final compact = <String, dynamic>{
      'id': product['id'], 'name': product['name'], 'permalink': product['permalink'],
      'images': images, 'prices': product['prices'], 'short_description': product['short_description'],
      'description': product['description'], 'average_rating': product['average_rating'],
      'stock_status': product['stock_status'],
    };
    saved.insert(0, compact);
    await prefs.setStringList(ArkTenantScope.accountKey('recent_viewed', customerToken), saved.take(12).map(jsonEncode).toList());
  }

  Future<void> _openRecentlyViewed() async {
    final prefs = await SharedPreferences.getInstance();
    final rows = <Map<String, dynamic>>[];
    for (final entry in prefs.getStringList(ArkTenantScope.accountKey('recent_viewed', customerToken)) ?? []) {
      try {
        final value = jsonDecode(entry);
        if (value is Map && value['id'] != null && (value['name'] ?? '').toString().trim().isNotEmpty) {
          rows.add(Map<String, dynamic>.from(value));
        }
      } catch (_) {}
    }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => RecentlyViewedPage(
      products: rows,
      onOpen: (product) {
        Navigator.pop(context);
        Navigator.push(context, MaterialPageRoute(builder: (_) => ProductDetailsPage(
          product: product,
          onAddToCart: () => _addToCart(product),
          onBuyNow: () => _buyNow(product),
          isWishlisted: wishlist.any((e) => e['id'] == product['id']),
          onWishlist: () => setState(() {
            wishlist.any((e) => e['id'] == product['id'])
              ? wishlist.removeWhere((e) => e['id'] == product['id'])
              : wishlist.add(product);
          }),
          appBar: _buildConfiguredAppBar('product'),
            floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
        )));
      },
    )));
  }

  Widget productCard(
    Map<String, dynamic> p, {
    double radius = 12,
    double elevation = 0.5,
    Map<String, dynamic>? settings,
  }) {
    final id = (p['id'] as num?)?.toInt() ?? 0;
    final liked = wishlist.any((e) => e['id'] == id);
    final cardSettings = settings ?? const <String, dynamic>{};
    final showCardImage = cardSettings['show_product_image'] != false;
    final showCardTitle = cardSettings['show_product_title'] != false;
    final showCardPrice = cardSettings['show_product_price'] != false;
    final showCardDiscount = cardSettings['show_product_discount'] != false;
    final showCardWishlist = cardSettings['show_wishlist'] != false;
    final showCardShare = cardSettings['show_share'] != false;
    final showCardAddToCart = cardSettings['show_add_to_cart'] != false;
    final productImageHeight = ((cardSettings['product_image_height'] as num?)?.toDouble() ?? 160).clamp(72, 360).toDouble();
    final cardPrices = p['prices'] is Map ? p['prices'] as Map : const {};
    final regularMinor = int.tryParse((cardPrices['regular_price'] ?? p['regular_price'] ?? '').toString()) ?? 0;
    final saleMinor = int.tryParse((cardPrices['sale_price'] ?? p['sale_price'] ?? '').toString()) ?? 0;
    final cardDiscount = regularMinor > 0 && saleMinor > 0 && saleMinor < regularMinor ? (((regularMinor - saleMinor) * 100) / regularMinor).round() : 0;
    return Material(
      color: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(radius.clamp(0, 60).toDouble()),
      child: InkWell(
        onTap: () {
          _rememberRecentlyViewed(p);
          Navigator.push(context, MaterialPageRoute(builder: (_) => ProductDetailsPage(
            product: p,
            onAddToCart: () => _addToCart(p),
            onBuyNow: () => _buyNow(p),
            isWishlisted: liked,
            onWishlist: () => setState(() {
              liked ? wishlist.removeWhere((e) => e['id'] == id) : wishlist.add(p);
            }),
            appBar: _buildConfiguredAppBar('product'), floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), loadNativeProductData: woo.getNativeProductData, onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
          )));
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showCardImage) SizedBox(height: productImageHeight, child: Stack(fit: StackFit.expand, children: [
            Container(
              color: Colors.transparent,
              child: imageUrl(p).isEmpty
                ? const Icon(Icons.image_outlined, size: 44, color: Colors.black26)
                : Image.network(imageUrl(p), fit: BoxFit.contain,
                    cacheWidth: (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio / 2).round().clamp(200, 1200),
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)),
            ),
            if (showCardWishlist || showCardShare) Positioned(right: 4, top: 4, child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (showCardWishlist) IconButton.filledTonal(onPressed: () => setState(() {
                liked ? wishlist.removeWhere((e) => e['id'] == id) : wishlist.add(p);
              }), icon: Icon(liked ? Icons.favorite : Icons.favorite_border, color: liked ? Colors.red : null)),
              if (showCardShare) IconButton.filledTonal(onPressed: () => Share.share('${p['name']}\\n${p['permalink'] ?? storeUrl}'), icon: const Icon(Icons.share_outlined)),
            ])),
          ])),
          if (showCardTitle) Padding(padding: const EdgeInsets.fromLTRB(9, 7, 9, 2), child: Text((p['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12))),
          if (showCardPrice) Padding(padding: const EdgeInsets.symmetric(horizontal: 9), child: Text(price(p), style: const TextStyle(fontWeight: FontWeight.w800, color: purple))),
          if (showCardDiscount && cardDiscount > 0) Padding(padding: const EdgeInsets.fromLTRB(9, 2, 9, 2), child: Text('$cardDiscount% OFF', style: const TextStyle(color: Color(0xFF16734A), fontWeight: FontWeight.w700, fontSize: 11))),
          if (showCardAddToCart) Padding(padding: const EdgeInsets.fromLTRB(7, 2, 7, 7), child: SizedBox(width: double.infinity, child: FilledButton.tonal(onPressed: () => _addToCart(p), child: const Text('ADD TO CART', style: TextStyle(fontSize: 10))))),
        ]),
      ),
    );
  }
  Future<void> _openDesigner() async {
    final token = customerToken;
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sign in to open ARK Designer.')));
      setState(() => tab = 4);
      return;
    }
    try {
      final response = await ArkCustomerApi(token).request('designer/config');
      if (response is Map && (response['pages'] is Map)) {
        // The bridge returns the existing ARK Designer WordPress config.
        // The editor reads this route itself; this call is a preflight only.
      }
    } catch (e) {
      final message = e.toString();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message.contains('No route was found')
              ? 'ARK Designer API route is missing. Update and activate ARK App Designer + ARK Native API Bridge.'
              : 'ARK Designer access failed. Sign in with a WordPress administrator account. $e'),
        ));
      }
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GlowHitDesignerPage(token: token)));
    // The Designer may have published while Shopping stayed alive. Always
    // re-fetch the public config when returning instead of relying on memory.
    await _loadDesignerConfig();
    if (mounted && tab == 0) setState(() {});
  }

  /// Loads the exact public Designer document used by Shopping Home.
  /// Never retain a stale cache when the server responds with a valid but empty
  /// published Home: empty is a real published state, not a reason to fall back.
  Future<void> _loadDesignerConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(ArkTenantScope.key('published_designer_config'));
    if (mounted) setState(() => designerConfigLoading = true);
    if (cached != null) {
      try {
        final decoded = jsonDecode(cached);
        if (decoded is Map) {
          final value = Map<String, dynamic>.from(decoded);
          if (mounted) setState(() => designerConfig = value);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_precacheDesignerImages(value));
          });
        }
      } catch (_) {}
    }

    try {
      final configUri = ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-designer/v1/config')
          .replace(queryParameters: {
        '_glowhit_refresh': DateTime.now().microsecondsSinceEpoch.toString(),
      }));
      final response = await http.get(
        configUri,
        headers: const {
          'Accept': 'application/json',
          'Cache-Control': 'no-cache, no-store, must-revalidate',
          'Pragma': 'no-cache',
        },
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Published Designer config returned HTTP ${response.statusCode}.');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['pages'] is! Map) {
        throw const FormatException('Published Designer config must contain a pages object.');
      }

      final value = Map<String, dynamic>.from(decoded);
      final rawPages = Map<String, dynamic>.from(value['pages'] as Map);
      final rawHome = rawPages['home'];
      if (rawHome is! Map || rawHome['sections'] is! List) {
        throw const FormatException('Published Home is missing its sections array.');
      }
      final home = Map<String, dynamic>.from(rawHome);
      final sections = (home['sections'] as List)
          .whereType<Map>()
          .map((section) => Map<String, dynamic>.from(section))
          .where((section) => section['visible'] != false)
          .toList(growable: false);
      home['sections'] = sections;
      rawPages['home'] = home;
      value['pages'] = rawPages;

      // Cache only the same published shape that the public Home renderer reads.
      await prefs.setString(ArkTenantScope.key('published_designer_config'), jsonEncode(value));
      // Warm Home component assets after updating the published configuration.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_precacheDesignerImages(value));
      });
      _sliderFutures.clear();
      _adsSliderFutures.clear();
      if (mounted) setState(() => designerConfig = value);
      debugPrint('[ARK Designer Sync] Published Home v${value['version'] ?? value['published_version'] ?? 'unknown'}: ${sections.length} visible sections');
    } catch (e, stack) {
      debugPrint('[ARK Designer Sync] Failed to fetch published Home: $e');
      debugPrintStack(stackTrace: stack);
      // Keep the last known-good cache only on network/server failure. A valid
      // server response containing [] intentionally clears the Shopping Home.
      if (cached == null && mounted) {
        setState(() => error = 'Could not sync published Home: $e');
      }
    } finally {
      if (mounted) setState(() => designerConfigLoading = false);
    }
  }

  Map<String, dynamic> _adsSliderPageSettings(String pageKey) {
    final raw = designerConfig['ads_sliders_settings'];
    final pageMap = raw is Map && raw['pages'] is Map ? raw['pages'] as Map : const {};
    final value = pageMap[pageKey];
    return value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{'enabled': true, 'include_trending': false, 'campaign_ids': <int>[]};
  }

  Future<Map<String, dynamic>> _loadProductAdsFeed(Map<String, dynamic> componentConfig) async {
    final rawSettings = _adsSliderPageSettings('product');
    final settings = <String, dynamic>{
      ...rawSettings,
      if (rawSettings['enabled'] == null) 'enabled': true,
      if (rawSettings['include_trending'] == null) 'include_trending': false,
      if (rawSettings['show_custom_products'] == null) 'show_custom_products': false,
      if (rawSettings['include_random_products'] == null) 'include_random_products': false,
      if (rawSettings['campaign_ids'] == null) 'campaign_ids': <int>[],
    };
    final enabled = settings['enabled'] != false && componentConfig['ads_enabled'] != false;
    final useAll = settings['use_all_campaigns'] is bool
        ? settings['use_all_campaigns'] == true
        : componentConfig['use_all_campaigns'] != false;
    final pageIdsRaw = settings['campaign_ids'];
    final pageIds = pageIdsRaw is List
        ? pageIdsRaw.map((e) => int.tryParse(e.toString()) ?? 0).where((id) => id > 0).toList()
        : <int>[];
    final componentIds = (componentConfig['campaign_ids'] as List? ?? const [])
        .map((e) => int.tryParse(e.toString()) ?? 0).where((id) => id > 0).toList();
    final campaignIds = useAll ? <int>[] : (pageIds.isNotEmpty ? pageIds : componentIds);
    final includeTrending = settings['include_trending'] == true || componentConfig['show_trending_items'] == true;
    final showCustom = settings['show_custom_products'] == true || componentConfig['show_custom_products'] == true;
    final customRaw = settings['custom_product_ids'] ?? componentConfig['custom_product_ids'];
    final customIds = showCustom && customRaw is List
        ? customRaw.map((e) => int.tryParse(e.toString()) ?? 0).where((id) => id > 0).take(30).toList()
        : <int>[];
    final includeRandom = settings['include_random_products'] == true || componentConfig['include_random_products'] == true;
    final randomLimit = (settings['random_product_count'] as num?)?.toInt() ??
        (componentConfig['random_product_count'] as num?)?.toInt() ?? 4;
    final source = (settings['trending_source'] ?? componentConfig['trending_source'] ?? 'best_selling').toString();
    final trendingLimit = (settings['trending_limit'] as num?)?.toInt() ??
        (componentConfig['trending_limit'] as num?)?.toInt() ?? 4;
    final pageConfig = <String, dynamic>{
      ...settings,
      'enabled': enabled,
      'use_all_campaigns': useAll,
      'campaign_ids': campaignIds,
      'include_trending': includeTrending,
      'show_trending_items': includeTrending,
      'trending_source': source,
      'trending_limit': trendingLimit,
      'show_custom_products': showCustom,
      'custom_product_ids': customIds,
      'include_random_products': includeRandom,
      'random_product_count': randomLimit,
    };
    if (!enabled) return <String, dynamic>{'_page_settings': pageConfig};
    // Product-page campaign cards come only from product['promos'], already
    // filtered by the independent Promo Slider plugin's exact target rules.
    // This additional feed is exclusively for the page owner's picked/trending/
    // random products, so it must not add broad, untargeted promo campaigns.
    final feed = await woo.getAdsSlidersFeed(
      page: 'product',
      campaignIds: const <int>[],
      filterCampaigns: true,
      includeTrending: includeTrending,
      trendingSource: source,
      trendingLimit: trendingLimit,
      customProductIds: customIds,
      includeRandom: includeRandom,
      randomLimit: randomLimit,
    );
    return <String, dynamic>{...feed, '_page_settings': pageConfig};
  }

  Widget _buildAdsSliderSection(Map<String, dynamic> config, {required String pageKey}) {
    final settings = _adsSliderPageSettings(pageKey);
    if (settings['enabled'] == false || config['ads_enabled'] == false) return const SizedBox.shrink();
    final componentIds = (config['campaign_ids'] as List? ?? const []).map((e) => int.tryParse(e.toString()) ?? 0).where((e) => e > 0).toList();
    final rawIds = settings['campaign_ids'];
    final pageIds = rawIds is List ? rawIds.map((e) => int.tryParse(e.toString()) ?? 0).where((e) => e > 0).toList() : <int>[];
    final useAll = settings['use_all_campaigns'] is bool
        ? settings['use_all_campaigns'] == true
        : config['use_all_campaigns'] != false;
    final ids = useAll ? <int>[] : (pageIds.isNotEmpty ? pageIds : componentIds);
    final includeTrending = settings['include_trending'] == true || config['show_trending_items'] == true;
    final showCustom = settings['show_custom_products'] == true || config['show_custom_products'] == true;
    final customIdsRaw = settings['custom_product_ids'] ?? config['custom_product_ids'];
    final customIds = showCustom && customIdsRaw is List
        ? customIdsRaw.map((e) => int.tryParse(e.toString()) ?? 0).where((id) => id > 0).take(30).toList()
        : <int>[];
    final includeRandom = settings['include_random_products'] == true || config['include_random_products'] == true;
    final randomLimit = (settings['random_product_count'] as num?)?.toInt() ?? (config['random_product_count'] as num?)?.toInt() ?? 4;
    if (!useAll && ids.isEmpty && !includeTrending && customIds.isEmpty && !includeRandom) {
      return const SizedBox.shrink();
    }
    final trendingSource = (settings['trending_source'] ?? config['trending_source'] ?? 'best_selling').toString();
    final trendingLimit = (settings['trending_limit'] as num?)?.toInt() ?? (config['trending_limit'] as num?)?.toInt() ?? 4;
    final key = '${pageKey}:${ids.join(',')}:${includeTrending}:${trendingSource}:${trendingLimit}:${customIds.join(',')}:${includeRandom}:${randomLimit}';
    final future = _adsSliderFutures.putIfAbsent(key, () => woo.getAdsSlidersFeed(
      page: pageKey, campaignIds: ids, filterCampaigns: !useAll,
      includeTrending: includeTrending, trendingSource: trendingSource,
      trendingLimit: trendingLimit, customProductIds: customIds,
      includeRandom: includeRandom, randomLimit: randomLimit,
    ));
    return FutureBuilder<Map<String, dynamic>>(
      key: ValueKey('ads-slider-$key-${config['id'] ?? ''}'),
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && snapshot.data == null) {
          return const Padding(padding: EdgeInsets.all(16), child: Center(child: SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))));
        }
        if (snapshot.hasError) {
          debugPrint('[ARK Ads Sliders] Feed failed for $pageKey: ${snapshot.error}');
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(children: [
              const Expanded(child: Text(
                'Offers could not load right now.',
                style: TextStyle(color: Colors.black54, fontSize: 12),
              )),
              TextButton.icon(
                onPressed: () {
                  _adsSliderFutures.remove(key);
                  setState(() {});
                },
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Retry'),
              ),
            ]),
          );
        }
        final data = snapshot.data ?? const <String, dynamic>{};
        List<Map<String, dynamic>> rows(String name) => data[name] is List
            ? (data[name] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : <Map<String, dynamic>>[];
        return AdsSliderComponent(
          key: ValueKey('ads-slider-render-$key'),
          config: <String, dynamic>{
            ...config, ...settings,
            'show_trending_items': includeTrending,
            'show_custom_products': showCustom,
            'include_random_products': includeRandom,
            'trending_source': trendingSource,
            'trending_limit': trendingLimit,
          },
          campaigns: rows('campaigns'),
          trendingProducts: rows('trending'),
          customProducts: rows('custom_products'),
          randomProducts: rows('random_products'),
          onProductTap: _openAdsProduct,
        );
      },
    );
  }

  void _openAdsProduct(Map<String, dynamic> product) {
    unawaited(_openAdsProductDetails(product));
  }

  Future<void> _openAdsProductDetails(Map<String, dynamic> promoCard) async {
    final id = int.tryParse((promoCard['id'] ?? '').toString()) ?? 0;
    if (id <= 0) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This promoted product has no valid WooCommerce product ID.')),
      );
      return;
    }
    try {
      // Promo feed cards intentionally contain only compact card fields.
      // Fetch the canonical Store API model before opening Product Details.
      final product = await woo.getProductById(id);
      if (!mounted) return;
      unawaited(_rememberRecentlyViewed(product));
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailsPage(
        product: product,
        onAddToCart: () => _addToCart(product),
        onBuyNow: () => _buyNow(product),
        isWishlisted: wishlist.any((entry) => entry['id'] == id),
        onWishlist: () => setState(() {
          wishlist.any((entry) => entry['id'] == id)
              ? wishlist.removeWhere((entry) => entry['id'] == id)
              : wishlist.add(product);
        }),
        appBar: _buildConfiguredAppBar('product'),
        floatingActionButton: _buildDesignerFloatingAction('product'),
        designerSections: _publishedProductSections(),
        loadNativeProductData: woo.getNativeProductData,
        onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
      )));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Product could not be opened: $error')),
      );
    }
  }

  List<Map<String, dynamic>> _publishedPageSections(String pageKey) {
    final rawPages = designerConfig['pages'];
    final rawPage = rawPages is Map ? rawPages[pageKey] : null;
    if (rawPage is! Map || rawPage['sections'] is! List) return <Map<String,dynamic>>[];
    return (rawPage['sections'] as List).whereType<Map>().where((section) => section['visible'] != false && section['enabled'] != false).map((section) => Map<String,dynamic>.from(section)).toList();
  }

  List<Map<String, dynamic>> _publishedProductSections() {
    final pages = designerConfig['pages'];
    final page = pages is Map ? pages['product'] : null;
    if (page is! Map || page['sections'] is! List) return <Map<String, dynamic>>[];
    return (page['sections'] as List)
        .whereType<Map>()
        .map((section) => Map<String, dynamic>.from(section))
        .where((section) => section['visible'] != false)
        .toList(growable: false);
  }

  Future<void> _loadStoreCategories() async {
    try {
      final response = await http.get(
        ArkTenantScope.storeUri('wp-json/wc/store/v1/products/categories', query: {'per_page':'40','hide_empty':'true'}),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return;
      final decoded = jsonDecode(response.body);
      if (decoded is List && mounted) {
        setState(() => storeCategories = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } catch (_) {}
  }

  Future<void> _precacheDesignerImages(Map<String, dynamic> config) async {
    // Prioritize App Bar assets so the header background is decoded before
    // the next visible Home frame. Then warm the first visible page assets.
    final urls = <String>{};
    final rawAppBar = config['app_bar'];
    if (rawAppBar is Map) {
      final appBar = Map<String, dynamic>.from(rawAppBar);
      for (final key in const ['background_image_url', 'logo_url', 'menu_header_image_url']) {
        final url = (appBar[key] ?? '').toString().trim();
        if (url.startsWith('https://') || url.startsWith('http://')) urls.add(url);
      }
    }
    final rawPages = config['pages'];
    if (rawPages is Map) {
      for (final rawPage in rawPages.values.whereType<Map>()) {
        final rawSections = rawPage['sections'];
        if (rawSections is! List) continue;
        for (final rawSection in rawSections.whereType<Map>()) {
          final section = resolveDesignerSectionProperties(
            Map<String, dynamic>.from(rawSection),
          );
          for (final key in const ['background_image_url','image_url','source_url','thumbnail_url']) {
            final url = (section[key] ?? '').toString().trim();
            if (url.startsWith('https://') || url.startsWith('http://')) urls.add(url);
          }
          for (final key in const ['children','slides']) {
            final children = section[key];
            if (children is! List) continue;
            for (final child in children.whereType<Map>()) {
              final url = (child['image_url'] ?? child['source_url'] ?? child['url'] ?? '').toString().trim();
              if (url.startsWith('https://') || url.startsWith('http://')) urls.add(url);
            }
          }
        }
      }
    }
    final cacheWidth = (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio)
        .round().clamp(320, 1600).toInt();
    await Future.wait(urls.take(12).map((url) async {
      if (!mounted) return;
      try {
        await precacheImage(
          ResizeImage(NetworkImage(url), width: cacheWidth),
          context,
        ).timeout(const Duration(seconds: 4));
      } catch (_) {
        // An unavailable image must never block the Home screen.
      }
    }));
  }

  Future<Map<String, dynamic>> _loadDesignerSlider(String key) async {
    final response = await http.get(
      ArkTenantScope.withDesigner(ArkAppConfig.resolve('wp-json/ark-designer/v1/sliders/$key')),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw Exception('Slider unavailable');
    final value = jsonDecode(response.body);
    if (value is! Map) throw Exception('Invalid slider response');
    return Map<String, dynamic>.from(value);
  }

  List<Map<String, dynamic>> _designerProducts(Map<String, dynamic> section) {
    final source = (section['source'] ?? 'latest').toString();
    final categoryId = (section['category_id'] as num?)?.toInt() ?? 0;
    final tagId = (section['tag_id'] as num?)?.toInt() ?? 0;
    var rows = products.where((p) {
      if (source == 'sale' || source == 'on_sale') return p['on_sale'] == true;
      if (source == 'featured') return p['is_featured'] == true;
      if (source == 'wishlist') return wishlist.any((w) => w['id'] == p['id']);
      if (source == 'best_selling') return (p['total_sales'] as num?) != null;
      if (source == 'new_arrival' || source == 'latest') return true;
      if (source == 'category' && categoryId > 0) {
        final ids = p['categories'] is List ? (p['categories'] as List).whereType<Map>().map((c) => (c['id'] as num?)?.toInt()).toList() : <int?>[];
        return ids.contains(categoryId);
      }
      if (source == 'tag' && tagId > 0) {
        final ids = p['tags'] is List ? (p['tags'] as List).whereType<Map>().map((tag) => (tag['id'] as num?)?.toInt()).toList() : <int?>[];
        return ids.contains(tagId);
      }
      return true;
    }).toList();
    if (source == 'top_rated') {
      rows.sort((a, b) => ((b['average_rating'] as num?) ?? 0).compareTo((a['average_rating'] as num?) ?? 0));
    } else if (source == 'best_selling') {
      rows.sort((a, b) => ((b['total_sales'] as num?) ?? 0).compareTo((a['total_sales'] as num?) ?? 0));
    } else if (source == 'new_arrival' || source == 'latest') {
      rows.sort((a, b) => (b['date_created'] ?? '').toString().compareTo((a['date_created'] ?? '').toString()));
    }
    final limit = (section['limit'] as num?)?.toInt() ?? 8;
    return rows.take(limit.clamp(1, 40)).toList();
  }

  Widget _designerNativeProductRole(
    String role,
    Map<String, dynamic> product,
    Map<String, dynamic> config,
    DesignerLayoutSpec layoutSpec,
  ) {
    final name = (product['name'] ?? 'Product').toString();
    final description = (product['description'] ?? product['short_description'] ?? '')
        .toString().replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final attributes = product['attributes'] is List
        ? (product['attributes'] as List).whereType<Map>().toList()
        : const <Map>[];
    final imageRows = product['images'] is List
        ? (product['images'] as List).whereType<Map>().toList()
        : const <Map>[];
    final imageUrls = imageRows
        .map((image) => (image['src'] ?? image['thumbnail'] ?? '').toString())
        .where((url) => url.isNotEmpty)
        .toList();
    final priceText = price(product);
    final regularText = (product['regular_price_html'] ?? '').toString()
        .replaceAll(RegExp(r'<[^>]*>'), '').trim();
    final prices = product['prices'] is Map ? product['prices'] as Map : const {};
    final regularMinor = int.tryParse((prices['regular_price'] ?? product['regular_price'] ?? '').toString()) ?? 0;
    final saleMinor = int.tryParse((prices['sale_price'] ?? product['sale_price'] ?? '').toString()) ?? 0;
    final discount = regularMinor > 0 && saleMinor > 0 && saleMinor < regularMinor
        ? (((regularMinor - saleMinor) * 100) / regularMinor).round()
        : 0;
    final titleColor = _safeColor((config['title_color'] ?? config['text_color'] ?? '#24212B').toString());
    final sectionTitle = (config['section_title'] ?? config['title'] ?? '').toString();
    final radius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
    final padding = layoutSpec.padding;
    final spacing = layoutSpec.mainAxisSpacing.clamp(0, 48).toDouble();

    Widget productImage(String url) => url.isEmpty
        ? const ColoredBox(color: Color(0xFFF3F1F6), child: Center(child: Icon(Icons.image_outlined)))
        : Image.network(url, fit: BoxFit.contain, width: double.infinity,
            errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image_outlined)));

    Widget heading(String value) => Text(
      value,
      style: TextStyle(
        color: titleColor,
        fontSize: (config['title_font_size'] as num?)?.toDouble() ?? 18,
        fontWeight: FontWeight.w700,
      ),
      textAlign: switch ((config['title_text_align'] ?? 'left').toString()) {
        'center' => TextAlign.center,
        'right' => TextAlign.right,
        _ => TextAlign.left,
      },
    );

    final content = switch (role) {
      'product_gallery' => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (config['show_title'] != false && sectionTitle.isNotEmpty) heading(sectionTitle),
          SizedBox(
            height: ((config['gallery_height'] as num?)?.toDouble() ?? layoutSpec.height)
                .clamp(120, 600).toDouble(),
            child: imageUrls.length > 1
                ? PageView.builder(
                    itemCount: imageUrls.length,
                    itemBuilder: (_, index) => productImage(imageUrls[index]),
                  )
                : productImage(imageUrls.isNotEmpty ? imageUrls.first : imageUrl(product)),
          ),
        ],
      ),
      'product_description' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(sectionTitle.isEmpty ? 'Description' : sectionTitle),
          const SizedBox(height: 8),
          if (config['show_description'] != false)
            Text(
              description.isEmpty ? 'Product description is not available.' : description,
              style: TextStyle(color: titleColor, fontSize: (config['description_font_size'] as num?)?.toDouble() ?? 15),
            ),
        ],
      ),
      'product_attributes' || 'product_specs' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(sectionTitle.isEmpty ? 'Specifications' : sectionTitle),
          const SizedBox(height: 8),
          if (config['show_sku'] != false && (product['sku'] ?? '').toString().isNotEmpty)
            _productInfoRow('SKU', product['sku'].toString()),
          if (config['show_vendor'] != false && (product['store_name'] ?? product['vendor_name'] ?? '').toString().isNotEmpty)
            _productInfoRow('Vendor', (product['store_name'] ?? product['vendor_name']).toString()),
          if (config['show_category'] != false && product['categories'] is List)
            _productInfoRow('Category', (product['categories'] as List).whereType<Map>()
                .map((item) => (item['name'] ?? '').toString()).where((value) => value.isNotEmpty).join(', ')),
          if (config['show_weight'] != false && (product['weight'] ?? '').toString().isNotEmpty)
            _productInfoRow('Weight', product['weight'].toString()),
          if (config['show_attributes'] != false)
            ...attributes.map((attribute) => _productInfoRow(
              (attribute['name'] ?? 'Attribute').toString(),
              (attribute['options'] is List ? (attribute['options'] as List).join(', ') : '').toString(),
            )),
        ],
      ),
      'product_delivery' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading((config['delivery_title'] ?? sectionTitle).toString().trim().isEmpty
              ? 'Delivery information' : (config['delivery_title'] ?? sectionTitle).toString()),
          const SizedBox(height: 6),
          Text((config['delivery_subtitle'] ?? 'Check delivery availability at your address.').toString()),
        ],
      ),
      'product_reviews' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(sectionTitle.isEmpty ? 'Customer reviews' : sectionTitle),
          const SizedBox(height: 6),
          Text('${product['average_rating'] ?? '0.0'} ★  ·  ${product['review_count'] ?? 0} reviews'),
        ],
      ),
      'product_offers' || 'product_recommended' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading(sectionTitle.isEmpty ? 'Offers' : sectionTitle),
          const SizedBox(height: 6),
          Text(discount > 0 ? '$discount% OFF' : 'Offers will appear when available'),
        ],
      ),
      'product_title' => heading(name),
      'product_price' => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(priceText, style: const TextStyle(color: purple, fontSize: 24, fontWeight: FontWeight.w800)),
          if (config['show_regular_price'] != false && regularText.isNotEmpty)
            Text(regularText, style: const TextStyle(decoration: TextDecoration.lineThrough)),
          if (config['show_discount'] != false && discount > 0)
            Text('$discount% OFF', style: const TextStyle(color: Color(0xFF16734A))),
        ],
      ),
      _ => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (config['show_title'] != false) heading(name),
          if (config['show_price'] != false)
            Text(priceText, style: const TextStyle(color: purple, fontWeight: FontWeight.w800, fontSize: 22)),
          if (config['show_discount'] != false && discount > 0)
            Text('$discount% OFF', style: const TextStyle(color: Color(0xFF16734A))),
          if (config['show_description'] == true && description.isNotEmpty)
            Text(description, maxLines: 4, overflow: TextOverflow.ellipsis),
          Wrap(spacing: 8, children: [
            if (config['show_wishlist'] != false)
              OutlinedButton.icon(onPressed: () => setState(() {
                wishlist.any((item) => item['id'] == product['id'])
                    ? wishlist.removeWhere((item) => item['id'] == product['id'])
                    : wishlist.add(product);
              }), icon: const Icon(Icons.favorite_border), label: const Text('Wishlist')),
            if (config['show_share'] != false)
              OutlinedButton.icon(onPressed: () => Share.share('$name\n${product['permalink'] ?? storeUrl}'),
                icon: const Icon(Icons.share_outlined), label: const Text('Share')),
            if (config['show_add_to_cart'] != false)
              FilledButton.tonal(onPressed: () => _addToCart(product), child: const Text('ADD TO CART')),
            if (config['show_buy_now'] == true)
              FilledButton(onPressed: () => _buyNow(product), child: const Text('BUY NOW')),
          ]),
        ],
      ),
    };

    return Container(
      width: double.infinity,
      margin: layoutSpec.margin,
      padding: padding,
      decoration: BoxDecoration(
        color: _safeColor((config['section_background'] ?? config['background_color'] ?? '#FFFFFF').toString()),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: (layoutSpec.elevation > 0)
            ? [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: layoutSpec.elevation * 2, offset: const Offset(0, 2))]
            : const [],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if ((role == 'product_price' || role == 'product_details') && sectionTitle.isNotEmpty)
            Padding(padding: EdgeInsets.only(bottom: spacing), child: heading(sectionTitle)),
          content,
        ],
      ),
    );
  }

  Widget _productInfoRow(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Text(label, style: const TextStyle(color: Colors.black54))),
      const SizedBox(width: 12),
      Expanded(child: Text(value, textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w600))),
    ]),
  );

  Widget _designerSection(Map<String, dynamic> section, {String pageKey = 'home'}) {
    final imageCacheWidth = (MediaQuery.of(context).size.width *
        MediaQuery.of(context).devicePixelRatio).round().clamp(320, 2048);
    // The normalized WordPress root is canonical. Legacy nested properties
    // only fill keys that were not returned at the root.
    final config = resolveDesignerSectionProperties(section);
    final type = normalizeDesignerBannerLayoutType({
      ...config,
      'designer_component_type': config['designer_component_type'] ?? config['type'] ?? '',
    });
    config['designer_component_type'] = type;
    config['visible'] = config['visible'] ?? config['enabled'] ?? true;
    if (config['visible'] == false) return const SizedBox.shrink();
    if (type == 'ads_slider') return _buildAdsSliderSection(config, pageKey: pageKey);
    final layoutSpec = DesignerLayoutSpec.fromMap(config);
    final title = (config['title'] ?? '').toString();
    final countdownEnabled = config['countdown_enabled'] == true;
    final countdownExpiry = DateTime.tryParse((config['countdown_time'] ?? '').toString());
    if (countdownEnabled && config['countdown_auto_hide'] == true && countdownExpiry != null) {
      final timerKey = (config['id'] ?? section['id'] ?? title).toString();
      _componentCountdownTimers.remove(timerKey)?.cancel();
      final remaining = countdownExpiry.difference(DateTime.now());
      if (remaining <= Duration.zero) return const SizedBox.shrink();
      _componentCountdownTimers[timerKey] = Timer(remaining, () {
        if (mounted) {
          _componentCountdownTimers.remove(timerKey);
          setState(() {});
        }
      });
    }
    final showTitle = config['show_title'] != false && title.isNotEmpty;
    final background = (config['section_background'] ?? 'transparent').toString();
    final backgroundImageUrl = (config['background_image_url'] ?? '').toString().trim();
    final textColor = (config['text_color'] ?? config['title_color'] ?? '#202733').toString();
    final titleAlignment = switch ((config['title_text_align'] ?? config['title_alignment'] ?? 'left').toString().toLowerCase()) {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
    TextStyle sectionTitleStyle() {
      final weight = (config['title_font_weight'] ?? 'bold').toString();
      final titleBackground = (config['title_background_color'] ?? '').toString();
      return _designerFontStyle(
        (config['font_family'] ?? 'Roboto').toString(),
        TextStyle(
        color: _safeColor(textColor),
        backgroundColor: titleBackground.isEmpty || titleBackground == '#00000000'
            ? null
            : _safeColor(titleBackground),
        fontSize: (config['title_font_size'] as num?)?.toDouble() ?? 18,
        fontWeight: weight == 'normal' ? FontWeight.normal
            : weight == 'medium' ? FontWeight.w500 : FontWeight.bold,
        fontStyle: config['italic'] == true ? FontStyle.italic : FontStyle.normal,
        fontFamily: (config['font_family'] ?? 'Roboto').toString(),
        letterSpacing: (config['letter_spacing'] as num?)?.toDouble() ?? 0,
        wordSpacing: (config['word_spacing'] as num?)?.toDouble() ?? 0,
      ));
    }
    Widget buildSectionHeading() {
      final layout = (config['title_countdown_layout'] ?? 'left').toString();
      final showCountdown = countdownEnabled && countdownExpiry != null;
      final size = (config['countdown_size'] as num?)?.toDouble() ?? 18;
      final countdown = showCountdown
          ? DesignerCountdownCard(
              target: countdownExpiry,
              size: size,
              backgroundColor: DesignerAppBarConfig.color(
                (config['countdown_background_color'] ?? '#51408F').toString(),
              ),
              textColor: DesignerAppBarConfig.color(
                (config['countdown_text_color'] ?? '#FFFFFF').toString(),
              ),
              labelColor: DesignerAppBarConfig.color(
                (config['countdown_label_color'] ?? '#EDE7F8').toString(),
              ),
            )
          : const SizedBox.shrink();
      final titleWidget = showTitle
          ? Expanded(
              child: Text(
                title,
                maxLines: (config['title_max_lines'] as num?)?.toInt() ?? 2,
                overflow: TextOverflow.ellipsis,
                textAlign: titleAlignment,
                style: sectionTitleStyle(),
              ),
            )
          : const SizedBox.shrink();

      if (layout == 'stack') {
        return Padding(
          padding: EdgeInsets.only(
            bottom: ((config['title_bottom_spacing'] as num?)?.toDouble() ?? 4)
                .clamp(0, 60).toDouble(),
          ),
          child: Column(
            crossAxisAlignment: titleAlignment == TextAlign.center
                ? CrossAxisAlignment.center
                : titleAlignment == TextAlign.right
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showTitle)
                SizedBox(
                  width: double.infinity,
                  child: Text(
                    title,
                    maxLines: (config['title_max_lines'] as num?)?.toInt() ?? 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: titleAlignment,
                    style: sectionTitleStyle(),
                  ),
                ),
              if (showCountdown) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: switch ((config['countdown_alignment'] ?? 'left').toString()) {
                    'center' => Alignment.center,
                    'right' => Alignment.centerRight,
                    _ => Alignment.centerLeft,
                  },
                  child: countdown,
                ),
              ],
            ],
          ),
        );
      }

      final rowAlignment = switch (layout) {
        'center' => MainAxisAlignment.center,
        'right' => MainAxisAlignment.end,
        _ => MainAxisAlignment.start,
      };
      return Padding(
        padding: EdgeInsets.only(
          bottom: ((config['title_bottom_spacing'] as num?)?.toDouble() ?? 4)
              .clamp(0, 60).toDouble(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: rowAlignment,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (showTitle) titleWidget,
            if (showTitle && showCountdown) const SizedBox(width: 8),
            if (showCountdown) countdown,
          ],
        ),
      );
    }
    final padding = layoutSpec.padding.top;
    final paddingLeft = layoutSpec.padding.left;
    final paddingRight = layoutSpec.padding.right;
    final mainAxisGap = layoutSpec.mainAxisSpacing;
    final crossAxisGap = layoutSpec.crossAxisSpacing;
    final margin = layoutSpec.margin;

    if (type == 'ark_live_slider' || type.startsWith('banner_') || config['designer_component_type']?.toString().startsWith('banner_') == true) {
      final key = (config['slider_key'] ?? '').toString();
      final inlineChildren = config['slides'] is List
          ? (config['slides'] as List)
          : (config['children'] is List ? config['children'] as List : const <dynamic>[]);
      final sectionMargin = margin;
      final normalizedInline = inlineChildren.whereType<Map>().map((slide) {
        final item = Map<String, dynamic>.from(slide);
        final mediaUrl = <dynamic>[
          item['media_url'], item['video_url'], item['image_url'],
          item['source_url'], item['url'], item['src'],
        ].map((value) => (value ?? '').toString().trim())
            .firstWhere((value) => value.isNotEmpty, orElse: () => '');
        final rawKind = (item['type'] ?? item['media_type'] ?? item['mime_type'] ?? '').toString().toLowerCase();
        final isVideo = rawKind == 'video' || rawKind.startsWith('video/') ||
            RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?

      Widget renderCarousel(List<Map<String, dynamic>> slides, Map<String, dynamic> settings) {
        final renderSlides = slides.map((raw) {
          final item = Map<String, dynamic>.from(raw);
          final mediaUrl = <dynamic>[
            item['media_url'], item['video_url'], item['image_url'],
            item['source_url'], item['url'], item['src'],
          ].map((value) => (value ?? '').toString().trim())
              .firstWhere((value) => value.isNotEmpty, orElse: () => '');
          final rawKind = (item['type'] ?? item['media_type'] ?? item['mime_type'] ?? '').toString().toLowerCase();
          final isVideo = rawKind == 'video' || rawKind.startsWith('video/') ||
              RegExp(r'\.(mp4|m4v|mov|webm)(?:[?#].*)?
        final height = renderSpec.height;
        final maxChildWidth = renderSpec.maxCrossAxisExtent ?? MediaQuery.of(context).size.width;
        // Width and viewport fraction are separate Designer controls:
        // width sizes the carousel shell; view_fraction sizes each slide.
        final carouselFraction = ((config['card_width'] ?? config['view_fraction']) as num?)
            ?.toDouble().clamp(.4, 1.0).toDouble() ?? .9;
        final childElevation = renderSpec.elevation;
        final intervalMs = ((settings['interval_ms'] ?? config['interval_ms'] ?? (((config['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000)) as num).toInt();
        final layout = (config['designer_component_type'] ?? config['type'] ?? '').toString();
        final bannerGrid = layout == 'banner_grid';
        final bannerGridLimit = ((config['limit'] as num?)?.toInt() ?? 8).clamp(1, 40);
        final bannerGridSlides = renderSlides.take(bannerGridLimit).toList();
        final bannerStyle = layout == 'banner_list' || layout == 'banner_scroll';
        final bannerGridColumns = renderSpec.crossAxisCount;
        final bannerGridAspect = renderSpec.crossAspectRatio.clamp(.4, 3.0);
        // The card slot follows Child Aspect Ratio only. Height and Width
        // size the media inside that slot and never resize the outer card.
        final bannerGridContentWidth = (MediaQuery.of(context).size.width -
                sectionMargin.horizontal - paddingLeft - paddingRight)
            .clamp(40.0, MediaQuery.of(context).size.width).toDouble();
        final bannerGridCardHeight = designerBannerGridCardExtent(
          availableWidth: bannerGridContentWidth,
          crossAxisCount: bannerGridColumns,
          crossAxisSpacing: crossAxisGap,
          aspectRatio: bannerGridAspect,
        );
        final bannerGridRows = (bannerGridSlides.length / bannerGridColumns).ceil().clamp(1, 40);
        final bannerGridHeight = bannerGridCardHeight * bannerGridRows + mainAxisGap * (bannerGridRows - 1);
        final sectionWidthFactor = bannerGrid ? 1.0 : renderSpec.widthFactor;
        return Align(
          alignment: designerSectionAlignment(config['alignment']),
          child: Container(
            // For Banner Grid, Width controls the media inside each stable card,
            // not the whole section shell. Other Banner layouts keep section Width.
            width: ((MediaQuery.of(context).size.width - sectionMargin.horizontal)
                .clamp(0, MediaQuery.of(context).size.width).toDouble() * sectionWidthFactor),
            margin: sectionMargin,
            decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
            padding: EdgeInsets.fromLTRB(
              paddingLeft,
              padding,
              paddingRight,
              (config['padding_bottom'] as num?)?.toDouble() ?? 12,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
            bannerGrid
                ? SizedBox(
                    height: bannerGridHeight,
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: bannerGridSlides.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: bannerGridColumns,
                        crossAxisSpacing: crossAxisGap,
                        mainAxisSpacing: mainAxisGap,
                        childAspectRatio: bannerGridAspect,
                      ),
                      itemBuilder: (_, index) {
                        final slide = bannerGridSlides[index];
                        final url = (slide['media_url'] ?? slide['source_url'] ?? slide['image_url'] ?? '').toString();
                        return LayoutBuilder(builder: (context, constraints) {
                          final mediaHeight = designerBannerGridChildExtent(
                            height,
                            constraints.maxHeight,
                          );
                          final mediaWidth = designerBannerGridChildWidth(
                            availableWidth: constraints.maxWidth,
                            mediaHeight: mediaHeight,
                            aspectRatio: bannerGridAspect,
                            widthFactor: renderSpec.widthFactor,
                            maxCrossAxisExtent: maxChildWidth,
                          );
                          final radius = renderSpec.borderRadius.clamp(0, 32).toDouble();
                          return Material(
                            color: _safeColor((config['card_background'] ?? config['tile_background'] ?? '#FFFFFF').toString()),
                            elevation: childElevation.clamp(0, 24).toDouble(),
                            shadowColor: Colors.black.withValues(alpha: .22),
                            borderRadius: BorderRadius.circular(radius),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openDesignerChildLink(slide),
                              child: Center(
                                // The card slot stays full-size. Height/Width only
                                // change the media viewport inside it, avoiding
                                // cropped image bottoms and unstable row geometry.
                                child: SizedBox(
                                  width: mediaWidth,
                                  height: mediaHeight,
                                  child: url.isEmpty
                                      ? const ColoredBox(color: Color(0xFFEDEAF2), child: Icon(Icons.image_outlined))
                                      : DesignerBannerMedia(
                                          url: url,
                                          mediaType: (slide['media_type'] ?? slide['type'] ?? 'image').toString(),
                                          fit: (slide['fit'] ?? config['image_fit'] ?? 'contain').toString(),
                                          autoplay: slide['autoplay'] == true || config['autoplay_video'] == true,
                                          loop: slide['loop'] != false,
                                        ),
                                ),
                              ),
                            ),
                          );
                        });
                      },
                    ),
                  )
                : bannerStyle
                ? LayoutBuilder(builder: (context, constraints) {
                    // Keep the published Banner Scroll child geometry identical
                    // to Designer preview: size from the inner content viewport,
                    // not the full device width (which ignores section margin/padding).
                    final childWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    // Banner List is a full vertical stack; Banner Scroll
                    // remains a bounded scroll viewport even when vertical.
                    final verticalList = layout == 'banner_list';
                    Widget buildBannerChild(Map<String, dynamic> slide) {
                      final url = (slide['media_url'] ?? slide['source_url'] ?? slide['image_url'] ?? '').toString();
                      return SizedBox(
                        width: childWidth,
                        height: height.clamp(40, 500).toDouble(),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(renderSpec.borderRadius.clamp(0, 32).toDouble()),
                          child: InkWell(
                            onTap: () => _openDesignerChildLink(slide),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                url.isEmpty
                                    ? const ColoredBox(
                                        color: Color(0xFFEDEAF2),
                                        child: Icon(Icons.image_outlined),
                                      )
                                    : DesignerBannerMedia(
                                        url: url,
                                        mediaType: (slide['media_type'] ?? slide['type'] ?? 'image').toString(),
                                        fit: (slide['fit'] ?? config['image_fit'] ?? 'contain').toString(),
                                        autoplay: slide['autoplay'] == true || config['autoplay_video'] == true,
                                        loop: slide['loop'] != false,
                                      ),
                                if ((slide['title'] ?? '').toString().isNotEmpty)
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      color: Colors.black.withValues(alpha: .52),
                                      child: Text(
                                        slide['title'].toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: TextStyle(
                                          color: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                                          fontSize: (config['title_font_size'] as num?)?.toDouble() ?? 11,
                                          fontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                                              ? FontWeight.normal
                                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    if (verticalList) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: renderSlides.asMap().entries.map((entry) => Padding(
                          padding: EdgeInsets.only(
                            bottom: entry.key == renderSlides.length - 1 ? 0 : mainAxisGap,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: buildBannerChild(entry.value),
                          ),
                        )).toList(),
                      );
                    }
                    return SizedBox(
                      height: height.clamp(40, 500).toDouble(),
                      child: ListView.separated(
                        scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                        padding: EdgeInsets.zero,
                        itemCount: renderSlides.length,
                        separatorBuilder: (_, __) => renderSpec.horizontal
                            ? SizedBox(width: crossAxisGap)
                            : SizedBox(height: mainAxisGap),
                        itemBuilder: (_, index) => buildBannerChild(renderSlides[index]),
                      ),
                    );
                  })
                : LayoutBuilder(builder: (context, constraints) {
                    final carouselWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: carouselWidth,
                        height: height,
                        child: ArkDesignerBannerCarousel(
                          slides: renderSlides,
                          height: height,
                          radius: renderSpec.borderRadius.clamp(0, 32).toDouble(),
                          autoplay: config['autoplay'] != false,
                          interval: Duration(milliseconds: intervalMs.clamp(1000, 30000)),
                          pauseOnInteraction: config['pause_on_interaction'] != false,
                          showDots: config['control'] != false && config['show_dots'] == true,
                          showArrows: config['control'] != false && config['show_arrows'] == true,
                          fade: config['transition'] == 'fade',
                          viewFraction: carouselFraction,
                          elevation: childElevation.clamp(0, 12).toDouble(),
                          titleAlignment: titleAlignment,
                          titleFontSize: (config['title_font_size'] as num?)?.toDouble() ?? 16,
                          titleFontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                              ? FontWeight.normal
                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                          titleColor: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                          onSlideTap: _openDesignerChildLink,
                        ),
                      ),
                    );
                  }),
              ]),
          ),
        );
      }

      // Inline Designer children are the newest published source of truth.
      // SQL slider data remains a fallback for older sections that have no
      // inline children yet.
      if (normalizedInline.isNotEmpty) {
        return renderCarousel(normalizedInline, section);
      }
      if (key.isNotEmpty) {
        final future = _sliderFutures.putIfAbsent(key, () => _loadDesignerSlider(key));
        return FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (context, snapshot) {
            final payload = snapshot.data ?? <String, dynamic>{};
            final slides = payload['slides'] is List
                ? (payload['slides'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                : <Map<String, dynamic>>[];
            final settings = payload['settings'] is Map ? Map<String, dynamic>.from(payload['settings'] as Map) : <String, dynamic>{};
            if (slides.isEmpty) return SizedBox(height: (config['height_px'] as num?)?.toDouble() ?? 180, child: const Center(child: CircularProgressIndicator()));
            return renderCarousel(slides, settings);
          },
        );
      }
      if ((config['image_url'] ?? '').toString().isNotEmpty) {
        return renderCarousel([
          {'image_url': config['image_url'], 'title': title},
        ], section);
      }
      return const SizedBox.shrink();
    }
    if (type == 'category_grid' || type.startsWith('category_')) {
      final layout = (config['category_layout'] ?? config['layout_variant'] ?? type).toString().toLowerCase();
      final parentId = (config['category_id'] as num?)?.toInt() ?? 0;
      var rows = storeCategories.where((category) {
        if (parentId <= 0) return true;
        final parent = (category['parent'] as num?)?.toInt() ?? 0;
        return parent == parentId;
      }).toList();
      final limit = (config['limit'] as num?)?.toInt() ?? layoutSpec.fixedGridViewCount;
      rows = rows.take(limit.clamp(1, 100)).toList();
      if (rows.isEmpty) return const SizedBox.shrink();
      final cardRadius = layoutSpec.borderRadius.clamp(0, 28).toDouble();
      final cardHeight = layoutSpec.height;
      final childWidthFactor = layoutSpec.widthFactor;
      final categoryCardWidth = layoutSpec.maxCrossAxisExtent ?? 180;
      final categoryAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final categoryRowExtent = (cardHeight * (.9 / categoryAspect)).clamp(40, 600).toDouble();
      final cards = rows.map((category) {
        final image = category['image'] is Map ? (category['image'] as Map)['src']?.toString() ?? '' : '';
        final card = ClipRRect(
          borderRadius: BorderRadius.circular(cardRadius),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: image.isNotEmpty
                  ? Image.network(image, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined)))
                  : const Center(child: Icon(Icons.category_outlined, size: 34)),
            ),
            Padding(
              padding: const EdgeInsets.all(7),
              child: Text(
                (category['name'] ?? '').toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        );
        return card;
      }).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          (config['padding_left'] as num?)?.toDouble() ?? 12,
          padding,
          (config['padding_right'] as num?)?.toDouble() ?? 12,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('list_tile'))
            Column(children: rows.map((category) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: category['image'] is Map && ((category['image'] as Map)['src'] ?? '').toString().isNotEmpty
                  ? SizedBox(width: 52, height: 52, child: Image.network((category['image'] as Map)['src'].toString(), fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true))
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            )).toList())
          else if (layout.contains('list'))
            Column(children: cards.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == cards.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: categoryCardWidth * childWidthFactor, height: cardHeight, child: entry.value),
              ),
            )).toList())
          else if (layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: cardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                    ? SizedBox(width: crossAxisGap)
                    : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => SizedBox(
                  width: categoryCardWidth * childWidthFactor,
                  height: cardHeight,
                  child: cards[index],
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cards.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
                mainAxisExtent: categoryRowExtent,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: categoryCardWidth);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(width: childWidth, height: categoryRowExtent, child: cards[index]),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }

    if (DesignerComponentCatalog.isNativeProductRole(type)) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      return _designerNativeProductRole(type, rows.first, config, layoutSpec);
    }

    if (type == 'product_grid' || type == 'product_carousel' || type.startsWith('product_')) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      final layout = (config['layout_variant'] ?? config['designer_component_type'] ?? type).toString().toLowerCase();
      final maxCardWidth = layoutSpec.maxCrossAxisExtent ?? 174;
      final cardHeight = layoutSpec.height;
      final productAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final productRowExtentBase = (cardHeight * (.66 / productAspect)).clamp(40, 700).toDouble();
      final requestedCardFraction = ((config['card_width'] ?? config['view_fraction']) as num?)?.toDouble() ?? .46;
      final cardFraction = requestedCardFraction.clamp(.32, .82).toDouble();
      final availableCardWidth = (MediaQuery.of(context).size.width -
          margin.horizontal - paddingLeft - paddingRight).clamp(0, MediaQuery.of(context).size.width).toDouble();
      final requestedCardWidth = (availableCardWidth * cardFraction).clamp(0, maxCardWidth).toDouble();
      final liveProductCardHeight = productCardPreviewHeight(config, cardHeight).clamp(72, 700).toDouble();
      final productRowExtent = productRowExtentBase > liveProductCardHeight
          ? productRowExtentBase : liveProductCardHeight;
      final cardRadius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
      final cardElevation = layoutSpec.elevation;
      // Grid, List and Carousel all receive the same component settings.
      final cards = rows.map((product) => SizedBox(
        width: requestedCardWidth,
        height: liveProductCardHeight,
        child: productCard(product, radius: cardRadius, elevation: cardElevation, settings: config),
      )).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          paddingLeft,
          padding,
          paddingRight,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('carousel') || layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: liveProductCardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                  ? SizedBox(width: crossAxisGap)
                  : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => cards[index],
              ),
            )
          else if (layout.contains('list'))
            Column(children: rows.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == rows.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: requestedCardWidth,
                  height: liveProductCardHeight,
                  child: productCard(entry.value, radius: cardRadius, elevation: cardElevation, settings: config),
                ),
              ),
            )).toList())
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: rows.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                mainAxisExtent: productRowExtent,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(
                    constraints.maxWidth,
                    fallbackMaxCrossAxisExtent: maxCardWidth,
                  ).clamp(0, requestedCardWidth).toDouble();
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: childWidth,
                      height: liveProductCardHeight,
                      child: productCard(rows[index], radius: cardRadius, elevation: cardElevation, settings: config),
                    ),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Color _safeColor(String value) {
    final raw = value.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16);
    return Color(parsed == null ? 0xFF202733 : (raw.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  Map<String, dynamic>? _floatingActionForPage(String pageKey) {
    final raw = designerConfig['floating_actions'];
    final globalAction = raw is Map && raw[pageKey] is Map
        ? Map<String, dynamic>.from(raw[pageKey] as Map)
        : <String, dynamic>{};
    final pageRegistry = designerConfig['pages'];
    final pageData = pageRegistry is Map ? pageRegistry[pageKey] : null;
    final pageAction = pageData is Map ? pageData['floating_actions'] : null;
    final action = <String, dynamic>{
      ...globalAction,
      if (pageAction is Map) ...Map<String, dynamic>.from(pageAction),
    };
    return action.isNotEmpty && action['enabled'] == true ? action : null;
  }

  Widget? _buildDesignerFloatingAction(String pageKey) {
    final action = _floatingActionForPage(pageKey);
    if (action == null) return null;
    final size = ((action['size'] as num?)?.toDouble() ?? 56).clamp(40.0, 76.0).toDouble();
    final right = ((action['margin_right'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0).toDouble();
    final bottom = ((action['margin_bottom'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0);
    final family = (action['icon_family'] ?? 'Material').toString();
    final iconName = (action['icon'] ?? 'add').toString();
    return Padding(
      padding: EdgeInsets.only(right: right, bottom: bottom),
      child: SizedBox(
        width: size,
        height: size,
        child: FloatingActionButton(
          heroTag: 'ark-designer-fab-$pageKey',
          tooltip: (action['tooltip'] ?? '').toString().trim().isEmpty
              ? 'Open action' : action['tooltip'].toString(),
          backgroundColor: _safeColor((action['background_color'] ?? '#5B3A9E').toString()),
          foregroundColor: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
          onPressed: () => _handleDesignerFloatingAction(action),
          child: DesignerNavIcons.icon(
            family, iconName,
            color: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
            size: size * .43,
          ),
        ),
      ),
    );
  }

  Future<void> _handleDesignerFloatingAction(Map<String, dynamic> action) async {
    final type = (action['link_type'] ?? 'in_app').toString();
    final target = (action['link_value'] ?? '').toString().trim();
    if (target.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a destination for this Floating Action Button in Designer Settings.')),
      );
      return;
    }
    if (type == 'chrome' || type == 'deeplink') {
      final uri = Uri.tryParse(target);
      final allowed = uri != null && uri.scheme.isNotEmpty &&
          (type == 'chrome'
              ? const ['http', 'https'].contains(uri.scheme.toLowerCase()) && uri.host.isNotEmpty
              : const ['http', 'https', 'ark', 'glowhit', 'mailto', 'tel'].contains(uri.scheme.toLowerCase()));
      if (!allowed) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This Floating Action Button link is invalid.')),
        );
        return;
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this link.')),
      );
      return;
    }

    final pageKey = target.replaceFirst(RegExp(r'^page:'), '').trim();
    switch (pageKey) {
      case 'home':
      case 'store':
        if (mounted) setState(() => tab = 0);
        return;
      case 'search':
        if (mounted) {
          setState(() => tab = 0);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
          });
        }
        return;
      case 'categories':
        if (mounted) setState(() => tab = 1);
        return;
      case 'wishlist':
        if (mounted) setState(() => tab = 2);
        return;
      case 'cart':
        if (mounted) setState(() => tab = 3);
        return;
      case 'account':
        if (mounted) setState(() => tab = 4);
        return;
      case 'orders':
        if (customerToken == null || customerToken!.isEmpty) {
          if (mounted) {
            setState(() => tab = 4);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Please sign in to view your orders.')),
            );
          }
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => CustomerSectionPage(
            token: customerToken!,
            section: 'My Orders',
            floatingActionButton: _buildDesignerFloatingAction('orders'),
          ),
        ));
        return;
      case 'notifications':
        await _openNotifications();
        return;
      case 'product':
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Open a product first to use its Product page action.')),
        );
        return;
      default:
        final pages = designerConfig['pages'];
        final pageData = pages is Map ? pages[pageKey] : null;
        if (pageData is! Map) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The selected Designer page was not found.')),
          );
          return;
        }
        final sections = pageData['sections'] is List
            ? (pageData['sections'] as List).whereType<Map>()
                .where((section) => section['visible'] != false)
                .map((section) => Map<String, dynamic>.from(section)).toList()
            : <Map<String, dynamic>>[];
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? pageKey).toString())),
            body: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: sections.map(_designerSection).toList(),
            ),
            floatingActionButton: _buildDesignerFloatingAction(pageKey),
            bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
          ),
        ));
    }
  }

  Widget _designerCatalog() {
    final activePageKey = searchFocusNode.hasFocus ? 'search' : 'home';
    final page = designerConfig['pages'] is Map ? (designerConfig['pages'] as Map)[activePageKey] : null;
    final sections = page is Map && page['sections'] is List
        ? (page['sections'] as List).whereType<Map>()
            .where((section) => section['visible'] != false)
            .map((section) => Map<String, dynamic>.from(section)).toList()
        : const <Map<String, dynamic>>[];
    final sectionWidgets = sections.map((section) => _designerSection(section, pageKey: activePageKey)).toList();
    final config = DesignerAppBarConfig(json: designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : const {});
    // The App Bar collapses its top action/logo row during Home scrolling,
    // while Search and Delivery Address remain visible as pinned rows.
    final statusInset = MediaQuery.paddingOf(context).top;
    final pinnedRowsHeight = statusInset + config.compactRenderHeight;
    final fullHeaderHeight = (statusInset + config.renderHeight)
        .clamp(pinnedRowsHeight, 280.0).toDouble();
    return RefreshIndicator(
      onRefresh: _loadDesignerConfig,
      child: CustomScrollView(
        key: const PageStorageKey<String>('glowhit-home-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _GlowHitPinnedSearchAddressHeaderDelegate(
              minHeight: pinnedRowsHeight,
              maxHeight: fullHeaderHeight,
              backgroundColor: DesignerAppBarConfig.color(config.backgroundColor),
              childBuilder: (progress) => _buildConfiguredAppBar(
                'home',
                collapseProgress: progress,
              ) ?? const SizedBox.shrink(),
            ),
          ),
          if (sectionWidgets.isNotEmpty)
            SliverList(delegate: SliverChildBuilderDelegate(
              (context, index) => sectionWidgets[index],
              childCount: sectionWidgets.length,
            )),
          if (sectionWidgets.isEmpty && !designerConfigLoading)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('No components on this page.'))),
          const SliverToBoxAdapter(child: SizedBox(height: 96)), // Scroll clearance for the bottom navigation and Floating Action Button.
        ],
      ),
    );
  }

  Widget catalog() => designerConfig['pages'] is Map && ((designerConfig['pages'] as Map)['home'] is Map) && (((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List)
      ? _designerCatalog()
      : Column(children: [
    Container(margin: const EdgeInsets.symmetric(horizontal: 16), padding: const EdgeInsets.all(18), width: double.infinity, decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF33205F), Color(0xFF92517F)]), borderRadius: BorderRadius.circular(18)), child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('THE EVERYDAY EDIT', style: TextStyle(color: Colors.white70, letterSpacing: 2, fontSize: 10)), SizedBox(height: 8), Text('Find your next\nfavourite thing.', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)), SizedBox(height: 8), Text('SHOP THE COLLECTION  →', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))])),
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(12), child: Row(children: [
      for (final item in [('For You','date',false),('Deals','date',true),('Top Rated','rating',false),('Featured','popularity',false)])
        Padding(padding: const EdgeInsets.only(right: 8), child: OutlinedButton(onPressed: () => load(order: item.$2, sale: item.$3), child: Text(item.$1))),
    ])),
    if (loading) const Expanded(child: SizedBox.shrink())
    else if (error != null) Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.cloud_off, size: 42, color: Colors.deepOrange), const SizedBox(height: 12), Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.deepOrange)), const SizedBox(height: 12), FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Retry'))]))))
    else if (products.isEmpty) const Expanded(child: Center(child: Text('No products found. Try another search.')))
    else Expanded(child: GridView.builder(padding: const EdgeInsets.fromLTRB(12, 0, 12, 18), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .66, crossAxisSpacing: 10, mainAxisSpacing: 10), itemCount: products.length, itemBuilder: (_, i) => productCard(products[i]))),
  ]);
  Future<void> _openNavigationItem(DesignerNavigationItem item, int index) async {
    if (!mounted) return;
    setState(() => selectedNavigationIndex = index);
    final link = item.link.toLowerCase();
    if (const ['home', 'store'].contains(link)) {
      setState(() => tab = 0);
      return;
    }
    if (link == 'categories') {
      setState(() => tab = 1);
      return;
    }
    if (link == 'wishlist') {
      setState(() => tab = 2);
      return;
    }
    if (link == 'cart') {
      setState(() => tab = 3);
      return;
    }
    if (link == 'account') {
      setState(() => tab = 4);
      return;
    }
    if (link == 'search') {
      setState(() => tab = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
      });
      return;
    }
    if (link == 'page') {
      final pageKey = item.linkValue.trim().replaceFirst(RegExp(r'^page:'), '');
      final pages = designerConfig['pages'];
      final pageData = pages is Map ? pages[pageKey] : null;
      if (pageKey.isEmpty || pageData is! Map) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This native Page key was not found in the published Designer Pages.')),
        );
        return;
      }
      final sections = pageData['sections'] is List
          ? (pageData['sections'] as List)
              .whereType<Map>()
              .where((section) => section['visible'] != false)
              .map((section) => Map<String, dynamic>.from(section))
              .toList()
          : <Map<String, dynamic>>[];
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? item.label).toString())),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: sections.map(_designerSection).toList(),
          ),
          floatingActionButton: _buildDesignerFloatingAction(pageKey),
          bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
        ),
      ));
      return;
    }
    if (link == 'orders') {
      if (customerToken == null || customerToken!.isEmpty) {
        setState(() => tab = 4);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please sign in to view your orders.')),
        );
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CustomerSectionPage(
          token: customerToken!, section: 'My Orders',
          floatingActionButton: _buildDesignerFloatingAction('orders'),
        ),
      ));
      return;
    }

    var target = item.linkValue.trim();
    if (target.isEmpty) {
      target = switch (link) {
        'bookings' => '$storeUrl/bookings/',
        'posts' => '$storeUrl/blog/',
        'contact_form_7' => '$storeUrl/contact/',
        _ => '',
      };
    }
    if (target.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Add a Page URL for "${item.label}" in Navigation Bar settings.')),
      );
      return;
    }
    final uri = Uri.tryParse(target.contains('://') ? target : '$storeUrl/${target.replaceFirst(RegExp(r'^/+'), '')}');
    if (uri == null || !const ['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This Navigation link is not a valid HTTP or HTTPS URL.')),
      );
      return;
    }
    if (link == 'page') {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open this page.')));
      }
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NavigationWebPage(title: item.label, url: uri.toString()),
    ));
  }

  Future<void> _openSearchPage({String initialQuery = '', bool startVoice = false}) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GlowHitSearchPage(
        customerToken: customerToken,
        initialQuery: initialQuery,
        startVoice: startVoice,
        onOpenProduct: (product) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailsPage(
            product: product,
            onAddToCart: () => _addToCart(product),
            onBuyNow: () => _buyNow(product),
            isWishlisted: wishlist.any((e) => e['id'] == product['id']),
            onWishlist: () => setState(() {
              wishlist.any((e) => e['id'] == product['id'])
                  ? wishlist.removeWhere((e) => e['id'] == product['id'])
                  : wishlist.add(product);
            }),
            appBar: _buildConfiguredAppBar('product'),
            floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
          )));
        },
      ),
    ));
  }

  PreferredSizeWidget? _buildConfiguredAppBar(String pageKey, {double collapseProgress = 0}) {
    final globalAppBar = designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : <String, dynamic>{};
    final registry = designerConfig['pages'];
    final pageData = registry is Map ? registry[pageKey] : null;
    final pageAppBar = pageData is Map ? pageData['app_bar'] : null;
    final rawAppBar = <String, dynamic>{
      ...globalAppBar,
      if (pageAppBar is Map) ...Map<String, dynamic>.from(pageAppBar),
    };
    rawAppBar['address_label'] = deliveryAddressLabel;
    final config = DesignerAppBarConfig(json: rawAppBar);
    if (!config.enabled || !config.visibleOn(pageKey)) return null;
    final topInset = MediaQuery.paddingOf(context).top;
    final statusBackground = DesignerAppBarConfig.color(config.statusBarBackground);
    final statusForegroundBrightness = config.statusBarIconBrightness == 'light' ? Brightness.light : Brightness.dark;
    final systemStyle = SystemUiOverlayStyle(
      statusBarColor: config.extendUnderStatusBar ? Colors.transparent : statusBackground,
      statusBarIconBrightness: statusForegroundBrightness,
      statusBarBrightness: config.statusBarIconBrightness == 'light' ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
    );
    final progress = collapseProgress.clamp(0.0, 1.0).toDouble();
    final renderedHeight = config.renderHeight -
        ((config.renderHeight - config.compactRenderHeight) * progress);
    return PreferredSize(
      preferredSize: Size.fromHeight(renderedHeight + topInset),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemStyle,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: topInset,
            child: Stack(fit: StackFit.expand, children: [
              if (config.extendUnderStatusBar && config.backgroundImageUrl.isNotEmpty)
                Image.network(config.backgroundImageUrl, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => ColoredBox(color: DesignerAppBarConfig.color(config.backgroundColor))),
              if (!config.extendUnderStatusBar || config.backgroundImageUrl.isEmpty)
                ColoredBox(color: config.extendUnderStatusBar ? DesignerAppBarConfig.color(config.backgroundColor) : statusBackground),
            ]),
          ),
          SizedBox(
            height: renderedHeight,
            child: DesignerAppBarView(
        config: config,
        collapseProgress: progress,
        pageKey: pageKey,
        cartCount: cartCount,
        searchController: searchController,
        searchFocusNode: searchFocusNode,
        onSearchSubmitted: (value) {
          _openSearchPage(initialQuery: value.trim());
        },
        onMenu: () => _openAppBarMenu(pageKey),
        onCart: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 3);
        },
        onSearch: () {
          _openSearchPage(initialQuery: searchController.text);
        },
        onVoiceSearch: () {
          _openSearchPage(initialQuery: searchController.text, startVoice: true);
        },
        onWishlist: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 2);
        },
        onRefresh: () { load(); _refreshCart(); _loadDesignerConfig(); },
        onLocation: () async {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          final result = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(
            builder: (_) => DeliveryAddressPage(
              api: woo,
              customerToken: customerToken,
              initialAddress: Map<String, dynamic>.from(selectedDeliveryAddress),
            ),
          ));
          if (result != null && result['cart'] is Map && mounted) {
            setState(() => liveCart = Map<String, dynamic>.from(result['cart'] as Map));
          }
          await _loadSelectedDeliveryAddress();
        },
        onCustomAction: (action) {
          if (_isNestedAppBarPage(pageKey) && (action['link_type'] ?? 'page') == 'page') Navigator.of(context).pop();
          _openAppBarCustomAction(action);
        },
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildDesignerBottomNavigation({String? pageKey}) {
    final registry = designerConfig['pages'];
    final pageData = pageKey != null && registry is Map ? registry[pageKey] : null;
    final pageNavigation = pageData is Map ? pageData['navigation_bar'] : null;
    final rawNavigation = pageNavigation is Map && pageNavigation.isNotEmpty
        ? pageNavigation
        : designerConfig['navigation_bar'];
    final config = DesignerNavigationConfig.fromJson(rawNavigation);
    final items = config.items.take(5).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final safeIndex = selectedNavigationIndex.clamp(0, items.length - 1);
    return BottomNavigationBar(
      currentIndex: safeIndex,
      onTap: (index) => _openNavigationItem(items[index], index),
      type: config.type == 'shifting' ? BottomNavigationBarType.shifting : BottomNavigationBarType.fixed,
      backgroundColor: navColorFromHex(config.backgroundColor),
      selectedItemColor: navColorFromHex(config.selectedColor, fallback: purple),
      unselectedItemColor: navColorFromHex(config.unselectedColor, fallback: Colors.grey),
      showSelectedLabels: config.showLabels,
      showUnselectedLabels: config.showLabels,
      elevation: config.elevation,
      items: items.map((item) {
        final isCart = item.link == 'cart';
        Widget withCartBadge(Widget child) {
          if (!isCart || cartCount <= 0) return child;
          return Badge(label: Text('$cartCount'), child: child);
        }
        return BottomNavigationBarItem(
          icon: withCartBadge(DesignerNavIcons.icon(item.iconFamily, item.iconName, color: navColorFromHex(item.iconColor))),
          activeIcon: withCartBadge(DesignerNavIcons.icon(item.activeIconFamily, item.activeIconName, color: navColorFromHex(item.activeIconColor))),
          label: item.label,
          backgroundColor: navColorFromHex(item.activeBackgroundColor),
        );
      }).toList(),
    );
  }

  Widget account() => AccountPanel(ordersAppBar: _buildConfiguredAppBar('orders'), onLogin: (token) { woo.setAccountToken(token); setState(() => customerToken = token); unawaited(_checkDesignerAdminAccess(force: true)); push.register(customerJwt: token); unawaited(_refreshCart()); unawaited(_loadSelectedDeliveryAddress()); unawaited(_refreshNotificationCount()); }, onLogout: () async { final token = customerToken; if (token != null) { try { await ArkCustomerApi(token).request('customer/logout', method: 'POST'); } catch (_) {} } woo.setAccountToken(null); try { await push.unlinkAccount(); } catch (_) {} final prefs = await SharedPreferences.getInstance(); await prefs.remove(ArkTenantScope.key('customer_session')); if (mounted) setState(() { customerToken = null; notificationCount = 0; }); }, token: customerToken, onRecentViewed: _openRecentlyViewed, ordersFloatingActionButton: _buildDesignerFloatingAction('orders'));
  @override Widget build(BuildContext context) {
    final titles = ['Shopping', 'Categories', 'Wishlist', 'Cart', 'Account'];
    Widget page;
    if (tab == 0) {
      page = catalog();
    } else if (tab == 1) {
      final sections = _publishedPageSections('categories').map((section) => _designerSection(section, pageKey: 'categories')).toList();
      page = ListView(children: [
        ...sections,
        if (sections.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Product categories are available from the store catalog.'))),
      ]);
    } else if (tab == 2) {
      final sections = _publishedPageSections('wishlist').map((section) => _designerSection(section, pageKey: 'wishlist')).toList();
      page = ListView(children: [
        ...sections,
        if (wishlist.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Your wishlist is empty')))
        else Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, childAspectRatio: .66, children: wishlist.map(productCard).toList())),
      ]);
    } else if (tab == 3) {
      page = _cartPage();
    } else {
      final sections = _publishedPageSections('account').map((section) => _designerSection(section, pageKey: 'account')).toList();
      page = Column(children: [
        ...sections,
        Expanded(child: account()),
      ]);
    }
    final currentPageKey = tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home') : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account';
    final configuredAppBar = _buildConfiguredAppBar(currentPageKey);
    final hasHomeDesignerSections = designerConfig['pages'] is Map &&
        (designerConfig['pages'] as Map)['home'] is Map &&
        ((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List;
    final useHomeSliverHeader = tab == 0 && hasHomeDesignerSections &&
        configuredAppBar != null;
    final PreferredSizeWidget? activeAppBar = configuredAppBar ??
        (shouldShowDefaultStoreAppBar(tab)
            ? AppBar(
                title: Text(titles[tab]),
                actions: [
                  IconButton(
                    tooltip: 'Notifications',
                    onPressed: _openNotifications,
                    icon: Stack(clipBehavior: Clip.none, children: [
                      const Icon(Icons.notifications_none_rounded),
                      if (notificationCount > 0)
                        Positioned(
                          right: -2,
                          top: -2,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                              border: Border.fromBorderSide(
                                BorderSide(color: Colors.white, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ],
              )
            : null);
    return PopScope<void>(
      canPop: tab == 0 && !searchFocusNode.hasFocus,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (searchFocusNode.hasFocus) {
          searchFocusNode.unfocus();
          return;
        }
        if (tab != 0) setState(() => tab = 0);
      },
      child: Scaffold(
      appBar: useHomeSliverHeader ? null : activeAppBar,
      body: SafeArea(top: false, child: page),
      floatingActionButton: _buildDesignerFloatingAction(
        tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home')
          : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account',
      ),
      bottomNavigationBar: _buildDesignerBottomNavigation()),
    );
  }
}

class AccountPanel extends StatefulWidget {
  const AccountPanel({super.key, required this.onLogin, required this.onLogout, required this.token, required this.onRecentViewed, this.ordersFloatingActionButton, this.ordersAppBar});
  final ValueChanged<String> onLogin;
  final VoidCallback onLogout;
  final VoidCallback onRecentViewed;
  final String? token;
  final Widget? ordersFloatingActionButton;
  final PreferredSizeWidget? ordersAppBar;
  @override State<AccountPanel> createState() => _AccountPanelState();
}

class _AccountPanelState extends State<AccountPanel> with SingleTickerProviderStateMixin {
  final user = TextEditingController();
  final pass = TextEditingController();
  bool busy = false, profileLoading = false;
  String? error;
  String displayName = 'Customer';
  String email = '';
  late final AnimationController _helloPulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900))..repeat(reverse: true);

  @override void initState() { super.initState(); if (widget.token != null) loadProfile(); }
  @override void didUpdateWidget(covariant AccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token && widget.token != null) loadProfile();
    if (widget.token == null) { displayName = 'Customer'; email = ''; }
  }
  @override void dispose() { user.dispose(); pass.dispose(); _helloPulse.dispose(); super.dispose(); }

  Future<void> loadProfile() async {
    final token = widget.token;
    if (token == null) return;
    setState(() => profileLoading = true);
    try {
      final value = await ArkCustomerApi(token).request('customer/me');
      if (!mounted || widget.token != token) return;
      if (value is Map) {
        final first = (value['first_name'] ?? '').toString().trim();
        final last = (value['last_name'] ?? '').toString().trim();
        final full = [first, last].where((v) => v.isNotEmpty).join(' ');
        final candidate = (value['display_name'] ?? '').toString().trim();
        setState(() {
          displayName = candidate.isNotEmpty ? candidate : (full.isNotEmpty ? full : 'Customer');
          email = (value['email'] ?? '').toString();
          profileLoading = false;
        });
      } else if (mounted) setState(() => profileLoading = false);
    } catch (_) {
      if (mounted) setState(() => profileLoading = false);
    }
  }

  Future<void> submit() async {
    setState(() { busy = true; error = null; });
    try {
      final token = await StoreApi.login(user.text, pass.text);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ArkTenantScope.key('customer_session'), token);
      widget.onLogin(token);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _menuTile(BuildContext context, IconData icon, String title, String subtitle, VoidCallback onTap) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .4))),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: Container(width: 45, height: 45, decoration: BoxDecoration(color: purple.withValues(alpha: .09), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: purple)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
        onTap: onTap,
      ),
    );
  }

  @override Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
    children: [
      if (widget.token == null) ...[
        const Text('Welcome back', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 7),
        const Text('Sign in to see your orders and shopping activity.'),
        const SizedBox(height: 22),
        TextField(controller: user, decoration: const InputDecoration(labelText: 'Email or username', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder())),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : submit, child: busy ? const CircularProgressIndicator() : const Text('SIGN IN')),
      ] else ...[
        AnimatedBuilder(
          animation: _helloPulse,
          builder: (context, child) => Transform.scale(scale: 0.985 + (_helloPulse.value * .015), child: child),
          child: Container(
            padding: const EdgeInsets.all(19),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF302052), Color(0xFF7356A6), Color(0xFF9B72B7)]),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [BoxShadow(color: purple.withValues(alpha: .20), blurRadius: 20, offset: const Offset(0, 9))],
            ),
            child: Row(children: [
              Container(width: 60, height: 60, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .17), shape: BoxShape.circle, border: Border.all(color: Colors.white54)),
                child: Center(child: Text(displayName.trim().isEmpty ? 'G' : displayName.trim().substring(0, 1).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800)))),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Hii,', style: TextStyle(color: Colors.white70, fontSize: 14)),
                Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                if (email.isNotEmpty) Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                if (profileLoading) const Padding(padding: EdgeInsets.only(top: 4), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
              ])),
              IconButton(
                tooltip: 'Edit profile',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile'))),
                icon: const Icon(Icons.edit_rounded, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: .16)),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        const Padding(padding: EdgeInsets.only(left: 3, bottom: 10), child: Text('MY ACCOUNT', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w800, color: purple))),
        _menuTile(context, Icons.receipt_long_rounded, 'My Orders', 'Track, cancel and review your purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'My Orders', floatingActionButton: widget.ordersFloatingActionButton, appBar: widget.ordersAppBar)))),
        _menuTile(context, Icons.download_for_offline_rounded, 'Downloads', 'Your available digital purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Downloads')))),
        _menuTile(context, Icons.location_on_rounded, 'Saved Addresses', 'Manage delivery addresses', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Saved Addresses')))),
        _menuTile(context, Icons.person_rounded, 'Edit Profile', 'Update your name and contact details', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile')))),
        _menuTile(context, Icons.history_rounded, 'Recently Viewed', 'Continue browsing products you opened', widget.onRecentViewed),
        const SizedBox(height: 5),
        OutlinedButton.icon(
          onPressed: widget.onLogout,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('LOG OUT'),
          style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.redAccent), padding: const EdgeInsets.symmetric(vertical: 15)),
        ),
      ],
    ],
  );
}

class RecentlyViewedPage extends StatelessWidget {
  const RecentlyViewedPage({super.key, required this.products, required this.onOpen});
  final List<Map<String, dynamic>> products;
  final ValueChanged<Map<String, dynamic>> onOpen;
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recently Viewed')),
    body: products.isEmpty
      ? const Center(child: Text('Products you view will appear here.'))
      : GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .68, crossAxisSpacing: 11, mainAxisSpacing: 11),
          itemCount: products.length,
          itemBuilder: (context, index) {
            final item = products[index];
            final images = item['images'] is List ? item['images'] as List : const [];
            final image = images.isNotEmpty && images.first is Map ? (images.first['src'] ?? images.first['thumbnail'] ?? '').toString() : '';
            final prices = item['prices'] is Map ? item['prices'] as Map : const {};
            final raw = int.tryParse((prices['price'] ?? '').toString()) ?? 0;
            final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
            final amount = prices.isEmpty ? '' : '${prices['currency_symbol'] ?? '₹'}${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}';
            return Card(clipBehavior: Clip.antiAlias, child: InkWell(
              onTap: () => onOpen(item),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: SizedBox(width: double.infinity, child: image.isEmpty ? const Icon(Icons.shopping_bag_outlined, size: 42) : Image.network(image, fit: BoxFit.contain, cacheWidth: (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio / 2).round().clamp(200, 1200), gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 2), child: Text((item['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 2, 10, 10), child: Text(amount, style: const TextStyle(color: purple, fontWeight: FontWeight.w800))),
              ]),
            ));
          },
        ),
  );
}

, caseSensitive: false).hasMatch(mediaUrl);
        item['media_type'] = isVideo ? 'video' : 'image';
        item['media_url'] = mediaUrl;
        item['image_url'] = isVideo ? '' : mediaUrl;
        item['source_url'] = mediaUrl;
        return item;
      }).where((slide) => slide['active'] != false &&
          (slide['media_url'] ?? '').toString().trim().isNotEmpty).toList();

      Widget renderCarousel(List<Map<String, dynamic>> slides, Map<String, dynamic> settings) {
        final renderSpec = DesignerLayoutSpec.fromMap(settings.isEmpty ? config : {...config, ...settings});
        final height = renderSpec.height;
        final maxChildWidth = renderSpec.maxCrossAxisExtent ?? MediaQuery.of(context).size.width;
        // Width and viewport fraction are separate Designer controls:
        // width sizes the carousel shell; view_fraction sizes each slide.
        final carouselFraction = ((config['card_width'] ?? config['view_fraction']) as num?)
            ?.toDouble().clamp(.4, 1.0).toDouble() ?? .9;
        final childElevation = renderSpec.elevation;
        final intervalMs = ((settings['interval_ms'] ?? config['interval_ms'] ?? (((config['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000)) as num).toInt();
        final layout = (config['designer_component_type'] ?? config['type'] ?? '').toString();
        final bannerGrid = layout == 'banner_grid';
        final bannerGridLimit = ((config['limit'] as num?)?.toInt() ?? 8).clamp(1, 40);
        final bannerGridSlides = slides.take(bannerGridLimit).toList();
        final bannerStyle = layout == 'banner_list' || layout == 'banner_scroll';
        final bannerGridColumns = renderSpec.crossAxisCount;
        final bannerGridAspect = renderSpec.crossAspectRatio.clamp(.4, 3.0);
        // Keep the published Home grid identical to Designer preview. The
        // previous 1.2 multiplier inflated each row by 20%, creating large
        // blank bands between Shop The Look tiles after publish.
        final bannerGridContentWidth = (MediaQuery.of(context).size.width -
                sectionMargin.horizontal - paddingLeft - paddingRight)
            .clamp(40.0, MediaQuery.of(context).size.width).toDouble();
        final bannerGridCardHeight = designerBannerGridCardExtent(
          availableWidth: bannerGridContentWidth,
          crossAxisCount: bannerGridColumns,
          crossAxisSpacing: crossAxisGap,
          aspectRatio: bannerGridAspect,
        );
        final bannerGridRows = (bannerGridSlides.length / bannerGridColumns).ceil().clamp(1, 40);
        final bannerGridHeight = bannerGridCardHeight * bannerGridRows + mainAxisGap * (bannerGridRows - 1);
        final sectionWidthFactor = bannerGrid ? 1.0 : renderSpec.widthFactor;
        return Align(
          alignment: designerSectionAlignment(config['alignment']),
          child: Container(
            // For Banner Grid, Width controls the media inside each stable card,
            // not the whole section shell. Other Banner layouts keep section Width.
            width: ((MediaQuery.of(context).size.width - sectionMargin.horizontal)
                .clamp(0, MediaQuery.of(context).size.width).toDouble() * sectionWidthFactor),
            margin: sectionMargin,
            decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
            padding: EdgeInsets.fromLTRB(
              paddingLeft,
              padding,
              paddingRight,
              (config['padding_bottom'] as num?)?.toDouble() ?? 12,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
            bannerGrid
                ? SizedBox(
                    height: bannerGridHeight,
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: bannerGridSlides.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: bannerGridColumns,
                        crossAxisSpacing: crossAxisGap,
                        mainAxisSpacing: mainAxisGap,
                        childAspectRatio: bannerGridAspect,
                      ),
                      itemBuilder: (_, index) {
                        final slide = bannerGridSlides[index];
                        final url = (slide['image_url'] ?? slide['source_url'] ?? '').toString();
                        return LayoutBuilder(builder: (context, constraints) {
                          final mediaHeight = designerBannerGridChildExtent(
                            height,
                            constraints.maxHeight,
                          );
                          final mediaWidth = designerBannerGridChildWidth(
                            availableWidth: constraints.maxWidth,
                            mediaHeight: mediaHeight,
                            aspectRatio: bannerGridAspect,
                            widthFactor: renderSpec.widthFactor,
                            maxCrossAxisExtent: maxChildWidth,
                          );
                          final radius = renderSpec.borderRadius.clamp(0, 32).toDouble();
                          return Material(
                            color: _safeColor((config['card_background'] ?? config['tile_background'] ?? '#FFFFFF').toString()),
                            elevation: childElevation.clamp(0, 24).toDouble(),
                            shadowColor: Colors.black.withValues(alpha: .22),
                            borderRadius: BorderRadius.circular(radius),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openDesignerChildLink(slide),
                              child: Center(
                                // The card slot stays full-size. Height/Width only
                                // change the media viewport inside it, avoiding
                                // cropped image bottoms and unstable row geometry.
                                child: SizedBox(
                                  width: mediaWidth,
                                  height: mediaHeight,
                                  child: url.isEmpty
                                      ? const ColoredBox(color: Color(0xFFEDEAF2), child: Icon(Icons.image_outlined))
                                      : DesignerBannerMedia(
                                          url: url,
                                          mediaType: (slide['media_type'] ?? slide['type'] ?? 'image').toString(),
                                          fit: (slide['fit'] ?? config['image_fit'] ?? 'contain').toString(),
                                          autoplay: slide['autoplay'] == true || config['autoplay_video'] == true,
                                          loop: slide['loop'] != false,
                                        ),
                                ),
                              ),
                            ),
                          );
                        });
                      },
                    ),
                  )
                : bannerStyle
                ? LayoutBuilder(builder: (context, constraints) {
                    // Keep the published Banner Scroll child geometry identical
                    // to Designer preview: size from the inner content viewport,
                    // not the full device width (which ignores section margin/padding).
                    final childWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    // Banner List is a full vertical stack; Banner Scroll
                    // remains a bounded scroll viewport even when vertical.
                    final verticalList = layout == 'banner_list';
                    Widget buildBannerChild(Map<String, dynamic> slide) {
                      final url = (slide['image_url'] ?? slide['source_url'] ?? '').toString();
                      return SizedBox(
                        width: childWidth,
                        height: height.clamp(40, 500).toDouble(),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(renderSpec.borderRadius.clamp(0, 32).toDouble()),
                          child: InkWell(
                            onTap: () => _openDesignerChildLink(slide),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                url.isEmpty
                                    ? const ColoredBox(
                                        color: Color(0xFFEDEAF2),
                                        child: Icon(Icons.image_outlined),
                                      )
                                    : Image.network(
                                        url,
                                        fit: BoxFit.cover,
                                        cacheWidth: imageCacheWidth,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.broken_image_outlined),
                                      ),
                                if ((slide['title'] ?? '').toString().isNotEmpty)
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      color: Colors.black.withValues(alpha: .52),
                                      child: Text(
                                        slide['title'].toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: TextStyle(
                                          color: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                                          fontSize: (config['title_font_size'] as num?)?.toDouble() ?? 11,
                                          fontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                                              ? FontWeight.normal
                                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    if (verticalList) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: slides.asMap().entries.map((entry) => Padding(
                          padding: EdgeInsets.only(
                            bottom: entry.key == slides.length - 1 ? 0 : mainAxisGap,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: buildBannerChild(entry.value),
                          ),
                        )).toList(),
                      );
                    }
                    return SizedBox(
                      height: height.clamp(40, 500).toDouble(),
                      child: ListView.separated(
                        scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                        padding: EdgeInsets.zero,
                        itemCount: slides.length,
                        separatorBuilder: (_, __) => renderSpec.horizontal
                            ? SizedBox(width: crossAxisGap)
                            : SizedBox(height: mainAxisGap),
                        itemBuilder: (_, index) => buildBannerChild(slides[index]),
                      ),
                    );
                  })
                : LayoutBuilder(builder: (context, constraints) {
                    final carouselWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: carouselWidth,
                        height: height,
                        child: ArkDesignerBannerCarousel(
                          slides: slides,
                          height: height,
                          radius: renderSpec.borderRadius.clamp(0, 32).toDouble(),
                          autoplay: config['autoplay'] != false,
                          interval: Duration(milliseconds: intervalMs.clamp(1000, 30000)),
                          pauseOnInteraction: config['pause_on_interaction'] != false,
                          showDots: config['control'] != false && config['show_dots'] == true,
                          showArrows: config['control'] != false && config['show_arrows'] == true,
                          fade: config['transition'] == 'fade',
                          viewFraction: carouselFraction,
                          elevation: childElevation.clamp(0, 12).toDouble(),
                          titleAlignment: titleAlignment,
                          titleFontSize: (config['title_font_size'] as num?)?.toDouble() ?? 16,
                          titleFontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                              ? FontWeight.normal
                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                          titleColor: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                          onSlideTap: _openDesignerChildLink,
                        ),
                      ),
                    );
                  }),
              ]),
          ),
        );
      }

      // Inline Designer children are the newest published source of truth.
      // SQL slider data remains a fallback for older sections that have no
      // inline children yet.
      if (normalizedInline.isNotEmpty) {
        return renderCarousel(normalizedInline, section);
      }
      if (key.isNotEmpty) {
        final future = _sliderFutures.putIfAbsent(key, () => _loadDesignerSlider(key));
        return FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (context, snapshot) {
            final payload = snapshot.data ?? <String, dynamic>{};
            final slides = payload['slides'] is List
                ? (payload['slides'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                : <Map<String, dynamic>>[];
            final settings = payload['settings'] is Map ? Map<String, dynamic>.from(payload['settings'] as Map) : <String, dynamic>{};
            if (slides.isEmpty) return SizedBox(height: (config['height_px'] as num?)?.toDouble() ?? 180, child: const Center(child: CircularProgressIndicator()));
            return renderCarousel(slides, settings);
          },
        );
      }
      if ((config['image_url'] ?? '').toString().isNotEmpty) {
        return renderCarousel([
          {'image_url': config['image_url'], 'title': title},
        ], section);
      }
      return const SizedBox.shrink();
    }
    if (type == 'category_grid' || type.startsWith('category_')) {
      final layout = (config['category_layout'] ?? config['layout_variant'] ?? type).toString().toLowerCase();
      final parentId = (config['category_id'] as num?)?.toInt() ?? 0;
      var rows = storeCategories.where((category) {
        if (parentId <= 0) return true;
        final parent = (category['parent'] as num?)?.toInt() ?? 0;
        return parent == parentId;
      }).toList();
      final limit = (config['limit'] as num?)?.toInt() ?? layoutSpec.fixedGridViewCount;
      rows = rows.take(limit.clamp(1, 100)).toList();
      if (rows.isEmpty) return const SizedBox.shrink();
      final cardRadius = layoutSpec.borderRadius.clamp(0, 28).toDouble();
      final cardHeight = layoutSpec.height;
      final childWidthFactor = layoutSpec.widthFactor;
      final categoryCardWidth = layoutSpec.maxCrossAxisExtent ?? 180;
      final categoryAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final categoryRowExtent = (cardHeight * (.9 / categoryAspect)).clamp(40, 600).toDouble();
      final cards = rows.map((category) {
        final image = category['image'] is Map ? (category['image'] as Map)['src']?.toString() ?? '' : '';
        final card = ClipRRect(
          borderRadius: BorderRadius.circular(cardRadius),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: image.isNotEmpty
                  ? Image.network(image, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined)))
                  : const Center(child: Icon(Icons.category_outlined, size: 34)),
            ),
            Padding(
              padding: const EdgeInsets.all(7),
              child: Text(
                (category['name'] ?? '').toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        );
        return card;
      }).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          (config['padding_left'] as num?)?.toDouble() ?? 12,
          padding,
          (config['padding_right'] as num?)?.toDouble() ?? 12,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('list_tile'))
            Column(children: rows.map((category) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: category['image'] is Map && ((category['image'] as Map)['src'] ?? '').toString().isNotEmpty
                  ? SizedBox(width: 52, height: 52, child: Image.network((category['image'] as Map)['src'].toString(), fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true))
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            )).toList())
          else if (layout.contains('list'))
            Column(children: cards.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == cards.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: categoryCardWidth * childWidthFactor, height: cardHeight, child: entry.value),
              ),
            )).toList())
          else if (layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: cardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                    ? SizedBox(width: crossAxisGap)
                    : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => SizedBox(
                  width: categoryCardWidth * childWidthFactor,
                  height: cardHeight,
                  child: cards[index],
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cards.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
                mainAxisExtent: categoryRowExtent,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: categoryCardWidth);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(width: childWidth, height: categoryRowExtent, child: cards[index]),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }

    if (DesignerComponentCatalog.isNativeProductRole(type)) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      return _designerNativeProductRole(type, rows.first, config, layoutSpec);
    }

    if (type == 'product_grid' || type == 'product_carousel' || type.startsWith('product_')) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      final layout = (config['layout_variant'] ?? config['designer_component_type'] ?? type).toString().toLowerCase();
      final maxCardWidth = layoutSpec.maxCrossAxisExtent ?? 174;
      final cardHeight = layoutSpec.height;
      final productAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final productRowExtentBase = (cardHeight * (.66 / productAspect)).clamp(40, 700).toDouble();
      final requestedCardFraction = ((config['card_width'] ?? config['view_fraction']) as num?)?.toDouble() ?? .46;
      final cardFraction = requestedCardFraction.clamp(.32, .82).toDouble();
      final availableCardWidth = (MediaQuery.of(context).size.width -
          margin.horizontal - paddingLeft - paddingRight).clamp(0, MediaQuery.of(context).size.width).toDouble();
      final requestedCardWidth = (availableCardWidth * cardFraction).clamp(0, maxCardWidth).toDouble();
      final liveProductCardHeight = productCardPreviewHeight(config, cardHeight).clamp(72, 700).toDouble();
      final productRowExtent = productRowExtentBase > liveProductCardHeight
          ? productRowExtentBase : liveProductCardHeight;
      final cardRadius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
      final cardElevation = layoutSpec.elevation;
      // Grid, List and Carousel all receive the same component settings.
      final cards = rows.map((product) => SizedBox(
        width: requestedCardWidth,
        height: liveProductCardHeight,
        child: productCard(product, radius: cardRadius, elevation: cardElevation, settings: config),
      )).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          paddingLeft,
          padding,
          paddingRight,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('carousel') || layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: liveProductCardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                  ? SizedBox(width: crossAxisGap)
                  : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => cards[index],
              ),
            )
          else if (layout.contains('list'))
            Column(children: rows.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == rows.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: requestedCardWidth,
                  height: liveProductCardHeight,
                  child: productCard(entry.value, radius: cardRadius, elevation: cardElevation, settings: config),
                ),
              ),
            )).toList())
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: rows.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                mainAxisExtent: productRowExtent,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(
                    constraints.maxWidth,
                    fallbackMaxCrossAxisExtent: maxCardWidth,
                  ).clamp(0, requestedCardWidth).toDouble();
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: childWidth,
                      height: liveProductCardHeight,
                      child: productCard(rows[index], radius: cardRadius, elevation: cardElevation, settings: config),
                    ),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Color _safeColor(String value) {
    final raw = value.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16);
    return Color(parsed == null ? 0xFF202733 : (raw.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  Map<String, dynamic>? _floatingActionForPage(String pageKey) {
    final raw = designerConfig['floating_actions'];
    final globalAction = raw is Map && raw[pageKey] is Map
        ? Map<String, dynamic>.from(raw[pageKey] as Map)
        : <String, dynamic>{};
    final pageRegistry = designerConfig['pages'];
    final pageData = pageRegistry is Map ? pageRegistry[pageKey] : null;
    final pageAction = pageData is Map ? pageData['floating_actions'] : null;
    final action = <String, dynamic>{
      ...globalAction,
      if (pageAction is Map) ...Map<String, dynamic>.from(pageAction),
    };
    return action.isNotEmpty && action['enabled'] == true ? action : null;
  }

  Widget? _buildDesignerFloatingAction(String pageKey) {
    final action = _floatingActionForPage(pageKey);
    if (action == null) return null;
    final size = ((action['size'] as num?)?.toDouble() ?? 56).clamp(40.0, 76.0).toDouble();
    final right = ((action['margin_right'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0).toDouble();
    final bottom = ((action['margin_bottom'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0);
    final family = (action['icon_family'] ?? 'Material').toString();
    final iconName = (action['icon'] ?? 'add').toString();
    return Padding(
      padding: EdgeInsets.only(right: right, bottom: bottom),
      child: SizedBox(
        width: size,
        height: size,
        child: FloatingActionButton(
          heroTag: 'ark-designer-fab-$pageKey',
          tooltip: (action['tooltip'] ?? '').toString().trim().isEmpty
              ? 'Open action' : action['tooltip'].toString(),
          backgroundColor: _safeColor((action['background_color'] ?? '#5B3A9E').toString()),
          foregroundColor: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
          onPressed: () => _handleDesignerFloatingAction(action),
          child: DesignerNavIcons.icon(
            family, iconName,
            color: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
            size: size * .43,
          ),
        ),
      ),
    );
  }

  Future<void> _handleDesignerFloatingAction(Map<String, dynamic> action) async {
    final type = (action['link_type'] ?? 'in_app').toString();
    final target = (action['link_value'] ?? '').toString().trim();
    if (target.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a destination for this Floating Action Button in Designer Settings.')),
      );
      return;
    }
    if (type == 'chrome' || type == 'deeplink') {
      final uri = Uri.tryParse(target);
      final allowed = uri != null && uri.scheme.isNotEmpty &&
          (type == 'chrome'
              ? const ['http', 'https'].contains(uri.scheme.toLowerCase()) && uri.host.isNotEmpty
              : const ['http', 'https', 'ark', 'glowhit', 'mailto', 'tel'].contains(uri.scheme.toLowerCase()));
      if (!allowed) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This Floating Action Button link is invalid.')),
        );
        return;
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this link.')),
      );
      return;
    }

    final pageKey = target.replaceFirst(RegExp(r'^page:'), '').trim();
    switch (pageKey) {
      case 'home':
      case 'store':
        if (mounted) setState(() => tab = 0);
        return;
      case 'search':
        if (mounted) {
          setState(() => tab = 0);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
          });
        }
        return;
      case 'categories':
        if (mounted) setState(() => tab = 1);
        return;
      case 'wishlist':
        if (mounted) setState(() => tab = 2);
        return;
      case 'cart':
        if (mounted) setState(() => tab = 3);
        return;
      case 'account':
        if (mounted) setState(() => tab = 4);
        return;
      case 'orders':
        if (customerToken == null || customerToken!.isEmpty) {
          if (mounted) {
            setState(() => tab = 4);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Please sign in to view your orders.')),
            );
          }
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => CustomerSectionPage(
            token: customerToken!,
            section: 'My Orders',
            floatingActionButton: _buildDesignerFloatingAction('orders'),
          ),
        ));
        return;
      case 'notifications':
        await _openNotifications();
        return;
      case 'product':
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Open a product first to use its Product page action.')),
        );
        return;
      default:
        final pages = designerConfig['pages'];
        final pageData = pages is Map ? pages[pageKey] : null;
        if (pageData is! Map) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The selected Designer page was not found.')),
          );
          return;
        }
        final sections = pageData['sections'] is List
            ? (pageData['sections'] as List).whereType<Map>()
                .where((section) => section['visible'] != false)
                .map((section) => Map<String, dynamic>.from(section)).toList()
            : <Map<String, dynamic>>[];
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? pageKey).toString())),
            body: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: sections.map(_designerSection).toList(),
            ),
            floatingActionButton: _buildDesignerFloatingAction(pageKey),
            bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
          ),
        ));
    }
  }

  Widget _designerCatalog() {
    final activePageKey = searchFocusNode.hasFocus ? 'search' : 'home';
    final page = designerConfig['pages'] is Map ? (designerConfig['pages'] as Map)[activePageKey] : null;
    final sections = page is Map && page['sections'] is List
        ? (page['sections'] as List).whereType<Map>()
            .where((section) => section['visible'] != false)
            .map((section) => Map<String, dynamic>.from(section)).toList()
        : const <Map<String, dynamic>>[];
    final sectionWidgets = sections.map((section) => _designerSection(section, pageKey: activePageKey)).toList();
    final config = DesignerAppBarConfig(json: designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : const {});
    // The App Bar collapses its top action/logo row during Home scrolling,
    // while Search and Delivery Address remain visible as pinned rows.
    final statusInset = MediaQuery.paddingOf(context).top;
    final pinnedRowsHeight = statusInset + config.compactRenderHeight;
    final fullHeaderHeight = (statusInset + config.renderHeight)
        .clamp(pinnedRowsHeight, 280.0).toDouble();
    return RefreshIndicator(
      onRefresh: _loadDesignerConfig,
      child: CustomScrollView(
        key: const PageStorageKey<String>('glowhit-home-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _GlowHitPinnedSearchAddressHeaderDelegate(
              minHeight: pinnedRowsHeight,
              maxHeight: fullHeaderHeight,
              backgroundColor: DesignerAppBarConfig.color(config.backgroundColor),
              childBuilder: (progress) => _buildConfiguredAppBar(
                'home',
                collapseProgress: progress,
              ) ?? const SizedBox.shrink(),
            ),
          ),
          if (sectionWidgets.isNotEmpty)
            SliverList(delegate: SliverChildBuilderDelegate(
              (context, index) => sectionWidgets[index],
              childCount: sectionWidgets.length,
            )),
          if (sectionWidgets.isEmpty && !designerConfigLoading)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('No components on this page.'))),
          const SliverToBoxAdapter(child: SizedBox(height: 96)), // Scroll clearance for the bottom navigation and Floating Action Button.
        ],
      ),
    );
  }

  Widget catalog() => designerConfig['pages'] is Map && ((designerConfig['pages'] as Map)['home'] is Map) && (((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List)
      ? _designerCatalog()
      : Column(children: [
    Container(margin: const EdgeInsets.symmetric(horizontal: 16), padding: const EdgeInsets.all(18), width: double.infinity, decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF33205F), Color(0xFF92517F)]), borderRadius: BorderRadius.circular(18)), child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('THE EVERYDAY EDIT', style: TextStyle(color: Colors.white70, letterSpacing: 2, fontSize: 10)), SizedBox(height: 8), Text('Find your next\nfavourite thing.', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)), SizedBox(height: 8), Text('SHOP THE COLLECTION  →', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))])),
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(12), child: Row(children: [
      for (final item in [('For You','date',false),('Deals','date',true),('Top Rated','rating',false),('Featured','popularity',false)])
        Padding(padding: const EdgeInsets.only(right: 8), child: OutlinedButton(onPressed: () => load(order: item.$2, sale: item.$3), child: Text(item.$1))),
    ])),
    if (loading) const Expanded(child: SizedBox.shrink())
    else if (error != null) Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.cloud_off, size: 42, color: Colors.deepOrange), const SizedBox(height: 12), Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.deepOrange)), const SizedBox(height: 12), FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Retry'))]))))
    else if (products.isEmpty) const Expanded(child: Center(child: Text('No products found. Try another search.')))
    else Expanded(child: GridView.builder(padding: const EdgeInsets.fromLTRB(12, 0, 12, 18), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .66, crossAxisSpacing: 10, mainAxisSpacing: 10), itemCount: products.length, itemBuilder: (_, i) => productCard(products[i]))),
  ]);
  Future<void> _openNavigationItem(DesignerNavigationItem item, int index) async {
    if (!mounted) return;
    setState(() => selectedNavigationIndex = index);
    final link = item.link.toLowerCase();
    if (const ['home', 'store'].contains(link)) {
      setState(() => tab = 0);
      return;
    }
    if (link == 'categories') {
      setState(() => tab = 1);
      return;
    }
    if (link == 'wishlist') {
      setState(() => tab = 2);
      return;
    }
    if (link == 'cart') {
      setState(() => tab = 3);
      return;
    }
    if (link == 'account') {
      setState(() => tab = 4);
      return;
    }
    if (link == 'search') {
      setState(() => tab = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
      });
      return;
    }
    if (link == 'page') {
      final pageKey = item.linkValue.trim().replaceFirst(RegExp(r'^page:'), '');
      final pages = designerConfig['pages'];
      final pageData = pages is Map ? pages[pageKey] : null;
      if (pageKey.isEmpty || pageData is! Map) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This native Page key was not found in the published Designer Pages.')),
        );
        return;
      }
      final sections = pageData['sections'] is List
          ? (pageData['sections'] as List)
              .whereType<Map>()
              .where((section) => section['visible'] != false)
              .map((section) => Map<String, dynamic>.from(section))
              .toList()
          : <Map<String, dynamic>>[];
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? item.label).toString())),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: sections.map(_designerSection).toList(),
          ),
          floatingActionButton: _buildDesignerFloatingAction(pageKey),
          bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
        ),
      ));
      return;
    }
    if (link == 'orders') {
      if (customerToken == null || customerToken!.isEmpty) {
        setState(() => tab = 4);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please sign in to view your orders.')),
        );
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CustomerSectionPage(
          token: customerToken!, section: 'My Orders',
          floatingActionButton: _buildDesignerFloatingAction('orders'),
        ),
      ));
      return;
    }

    var target = item.linkValue.trim();
    if (target.isEmpty) {
      target = switch (link) {
        'bookings' => '$storeUrl/bookings/',
        'posts' => '$storeUrl/blog/',
        'contact_form_7' => '$storeUrl/contact/',
        _ => '',
      };
    }
    if (target.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Add a Page URL for "${item.label}" in Navigation Bar settings.')),
      );
      return;
    }
    final uri = Uri.tryParse(target.contains('://') ? target : '$storeUrl/${target.replaceFirst(RegExp(r'^/+'), '')}');
    if (uri == null || !const ['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This Navigation link is not a valid HTTP or HTTPS URL.')),
      );
      return;
    }
    if (link == 'page') {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open this page.')));
      }
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NavigationWebPage(title: item.label, url: uri.toString()),
    ));
  }

  Future<void> _openSearchPage({String initialQuery = '', bool startVoice = false}) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GlowHitSearchPage(
        customerToken: customerToken,
        initialQuery: initialQuery,
        startVoice: startVoice,
        onOpenProduct: (product) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailsPage(
            product: product,
            onAddToCart: () => _addToCart(product),
            onBuyNow: () => _buyNow(product),
            isWishlisted: wishlist.any((e) => e['id'] == product['id']),
            onWishlist: () => setState(() {
              wishlist.any((e) => e['id'] == product['id'])
                  ? wishlist.removeWhere((e) => e['id'] == product['id'])
                  : wishlist.add(product);
            }),
            appBar: _buildConfiguredAppBar('product'),
            floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
          )));
        },
      ),
    ));
  }

  PreferredSizeWidget? _buildConfiguredAppBar(String pageKey, {double collapseProgress = 0}) {
    final globalAppBar = designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : <String, dynamic>{};
    final registry = designerConfig['pages'];
    final pageData = registry is Map ? registry[pageKey] : null;
    final pageAppBar = pageData is Map ? pageData['app_bar'] : null;
    final rawAppBar = <String, dynamic>{
      ...globalAppBar,
      if (pageAppBar is Map) ...Map<String, dynamic>.from(pageAppBar),
    };
    rawAppBar['address_label'] = deliveryAddressLabel;
    final config = DesignerAppBarConfig(json: rawAppBar);
    if (!config.enabled || !config.visibleOn(pageKey)) return null;
    final topInset = MediaQuery.paddingOf(context).top;
    final statusBackground = DesignerAppBarConfig.color(config.statusBarBackground);
    final statusForegroundBrightness = config.statusBarIconBrightness == 'light' ? Brightness.light : Brightness.dark;
    final systemStyle = SystemUiOverlayStyle(
      statusBarColor: config.extendUnderStatusBar ? Colors.transparent : statusBackground,
      statusBarIconBrightness: statusForegroundBrightness,
      statusBarBrightness: config.statusBarIconBrightness == 'light' ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
    );
    final progress = collapseProgress.clamp(0.0, 1.0).toDouble();
    final renderedHeight = config.renderHeight -
        ((config.renderHeight - config.compactRenderHeight) * progress);
    return PreferredSize(
      preferredSize: Size.fromHeight(renderedHeight + topInset),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemStyle,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: topInset,
            child: Stack(fit: StackFit.expand, children: [
              if (config.extendUnderStatusBar && config.backgroundImageUrl.isNotEmpty)
                Image.network(config.backgroundImageUrl, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => ColoredBox(color: DesignerAppBarConfig.color(config.backgroundColor))),
              if (!config.extendUnderStatusBar || config.backgroundImageUrl.isEmpty)
                ColoredBox(color: config.extendUnderStatusBar ? DesignerAppBarConfig.color(config.backgroundColor) : statusBackground),
            ]),
          ),
          SizedBox(
            height: renderedHeight,
            child: DesignerAppBarView(
        config: config,
        collapseProgress: progress,
        pageKey: pageKey,
        cartCount: cartCount,
        searchController: searchController,
        searchFocusNode: searchFocusNode,
        onSearchSubmitted: (value) {
          _openSearchPage(initialQuery: value.trim());
        },
        onMenu: () => _openAppBarMenu(pageKey),
        onCart: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 3);
        },
        onSearch: () {
          _openSearchPage(initialQuery: searchController.text);
        },
        onVoiceSearch: () {
          _openSearchPage(initialQuery: searchController.text, startVoice: true);
        },
        onWishlist: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 2);
        },
        onRefresh: () { load(); _refreshCart(); _loadDesignerConfig(); },
        onLocation: () async {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          final result = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(
            builder: (_) => DeliveryAddressPage(
              api: woo,
              customerToken: customerToken,
              initialAddress: Map<String, dynamic>.from(selectedDeliveryAddress),
            ),
          ));
          if (result != null && result['cart'] is Map && mounted) {
            setState(() => liveCart = Map<String, dynamic>.from(result['cart'] as Map));
          }
          await _loadSelectedDeliveryAddress();
        },
        onCustomAction: (action) {
          if (_isNestedAppBarPage(pageKey) && (action['link_type'] ?? 'page') == 'page') Navigator.of(context).pop();
          _openAppBarCustomAction(action);
        },
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildDesignerBottomNavigation({String? pageKey}) {
    final registry = designerConfig['pages'];
    final pageData = pageKey != null && registry is Map ? registry[pageKey] : null;
    final pageNavigation = pageData is Map ? pageData['navigation_bar'] : null;
    final rawNavigation = pageNavigation is Map && pageNavigation.isNotEmpty
        ? pageNavigation
        : designerConfig['navigation_bar'];
    final config = DesignerNavigationConfig.fromJson(rawNavigation);
    final items = config.items.take(5).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final safeIndex = selectedNavigationIndex.clamp(0, items.length - 1);
    return BottomNavigationBar(
      currentIndex: safeIndex,
      onTap: (index) => _openNavigationItem(items[index], index),
      type: config.type == 'shifting' ? BottomNavigationBarType.shifting : BottomNavigationBarType.fixed,
      backgroundColor: navColorFromHex(config.backgroundColor),
      selectedItemColor: navColorFromHex(config.selectedColor, fallback: purple),
      unselectedItemColor: navColorFromHex(config.unselectedColor, fallback: Colors.grey),
      showSelectedLabels: config.showLabels,
      showUnselectedLabels: config.showLabels,
      elevation: config.elevation,
      items: items.map((item) {
        final isCart = item.link == 'cart';
        Widget withCartBadge(Widget child) {
          if (!isCart || cartCount <= 0) return child;
          return Badge(label: Text('$cartCount'), child: child);
        }
        return BottomNavigationBarItem(
          icon: withCartBadge(DesignerNavIcons.icon(item.iconFamily, item.iconName, color: navColorFromHex(item.iconColor))),
          activeIcon: withCartBadge(DesignerNavIcons.icon(item.activeIconFamily, item.activeIconName, color: navColorFromHex(item.activeIconColor))),
          label: item.label,
          backgroundColor: navColorFromHex(item.activeBackgroundColor),
        );
      }).toList(),
    );
  }

  Widget account() => AccountPanel(ordersAppBar: _buildConfiguredAppBar('orders'), onLogin: (token) { woo.setAccountToken(token); setState(() => customerToken = token); unawaited(_checkDesignerAdminAccess(force: true)); push.register(customerJwt: token); unawaited(_refreshCart()); unawaited(_loadSelectedDeliveryAddress()); unawaited(_refreshNotificationCount()); }, onLogout: () async { final token = customerToken; if (token != null) { try { await ArkCustomerApi(token).request('customer/logout', method: 'POST'); } catch (_) {} } woo.setAccountToken(null); try { await push.unlinkAccount(); } catch (_) {} final prefs = await SharedPreferences.getInstance(); await prefs.remove(ArkTenantScope.key('customer_session')); if (mounted) setState(() { customerToken = null; notificationCount = 0; }); }, token: customerToken, onRecentViewed: _openRecentlyViewed, ordersFloatingActionButton: _buildDesignerFloatingAction('orders'));
  @override Widget build(BuildContext context) {
    final titles = ['Shopping', 'Categories', 'Wishlist', 'Cart', 'Account'];
    Widget page;
    if (tab == 0) {
      page = catalog();
    } else if (tab == 1) {
      final sections = _publishedPageSections('categories').map((section) => _designerSection(section, pageKey: 'categories')).toList();
      page = ListView(children: [
        ...sections,
        if (sections.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Product categories are available from the store catalog.'))),
      ]);
    } else if (tab == 2) {
      final sections = _publishedPageSections('wishlist').map((section) => _designerSection(section, pageKey: 'wishlist')).toList();
      page = ListView(children: [
        ...sections,
        if (wishlist.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Your wishlist is empty')))
        else Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, childAspectRatio: .66, children: wishlist.map(productCard).toList())),
      ]);
    } else if (tab == 3) {
      page = _cartPage();
    } else {
      final sections = _publishedPageSections('account').map((section) => _designerSection(section, pageKey: 'account')).toList();
      page = Column(children: [
        ...sections,
        Expanded(child: account()),
      ]);
    }
    final currentPageKey = tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home') : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account';
    final configuredAppBar = _buildConfiguredAppBar(currentPageKey);
    final hasHomeDesignerSections = designerConfig['pages'] is Map &&
        (designerConfig['pages'] as Map)['home'] is Map &&
        ((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List;
    final useHomeSliverHeader = tab == 0 && hasHomeDesignerSections &&
        configuredAppBar != null;
    final PreferredSizeWidget? activeAppBar = configuredAppBar ??
        (shouldShowDefaultStoreAppBar(tab)
            ? AppBar(
                title: Text(titles[tab]),
                actions: [
                  IconButton(
                    tooltip: 'Notifications',
                    onPressed: _openNotifications,
                    icon: Stack(clipBehavior: Clip.none, children: [
                      const Icon(Icons.notifications_none_rounded),
                      if (notificationCount > 0)
                        Positioned(
                          right: -2,
                          top: -2,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                              border: Border.fromBorderSide(
                                BorderSide(color: Colors.white, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ],
              )
            : null);
    return PopScope<void>(
      canPop: tab == 0 && !searchFocusNode.hasFocus,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (searchFocusNode.hasFocus) {
          searchFocusNode.unfocus();
          return;
        }
        if (tab != 0) setState(() => tab = 0);
      },
      child: Scaffold(
      appBar: useHomeSliverHeader ? null : activeAppBar,
      body: SafeArea(top: false, child: page),
      floatingActionButton: _buildDesignerFloatingAction(
        tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home')
          : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account',
      ),
      bottomNavigationBar: _buildDesignerBottomNavigation()),
    );
  }
}

class AccountPanel extends StatefulWidget {
  const AccountPanel({super.key, required this.onLogin, required this.onLogout, required this.token, required this.onRecentViewed, this.ordersFloatingActionButton, this.ordersAppBar});
  final ValueChanged<String> onLogin;
  final VoidCallback onLogout;
  final VoidCallback onRecentViewed;
  final String? token;
  final Widget? ordersFloatingActionButton;
  final PreferredSizeWidget? ordersAppBar;
  @override State<AccountPanel> createState() => _AccountPanelState();
}

class _AccountPanelState extends State<AccountPanel> with SingleTickerProviderStateMixin {
  final user = TextEditingController();
  final pass = TextEditingController();
  bool busy = false, profileLoading = false;
  String? error;
  String displayName = 'Customer';
  String email = '';
  late final AnimationController _helloPulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900))..repeat(reverse: true);

  @override void initState() { super.initState(); if (widget.token != null) loadProfile(); }
  @override void didUpdateWidget(covariant AccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token && widget.token != null) loadProfile();
    if (widget.token == null) { displayName = 'Customer'; email = ''; }
  }
  @override void dispose() { user.dispose(); pass.dispose(); _helloPulse.dispose(); super.dispose(); }

  Future<void> loadProfile() async {
    final token = widget.token;
    if (token == null) return;
    setState(() => profileLoading = true);
    try {
      final value = await ArkCustomerApi(token).request('customer/me');
      if (!mounted || widget.token != token) return;
      if (value is Map) {
        final first = (value['first_name'] ?? '').toString().trim();
        final last = (value['last_name'] ?? '').toString().trim();
        final full = [first, last].where((v) => v.isNotEmpty).join(' ');
        final candidate = (value['display_name'] ?? '').toString().trim();
        setState(() {
          displayName = candidate.isNotEmpty ? candidate : (full.isNotEmpty ? full : 'Customer');
          email = (value['email'] ?? '').toString();
          profileLoading = false;
        });
      } else if (mounted) setState(() => profileLoading = false);
    } catch (_) {
      if (mounted) setState(() => profileLoading = false);
    }
  }

  Future<void> submit() async {
    setState(() { busy = true; error = null; });
    try {
      final token = await StoreApi.login(user.text, pass.text);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ArkTenantScope.key('customer_session'), token);
      widget.onLogin(token);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _menuTile(BuildContext context, IconData icon, String title, String subtitle, VoidCallback onTap) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .4))),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: Container(width: 45, height: 45, decoration: BoxDecoration(color: purple.withValues(alpha: .09), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: purple)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
        onTap: onTap,
      ),
    );
  }

  @override Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
    children: [
      if (widget.token == null) ...[
        const Text('Welcome back', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 7),
        const Text('Sign in to see your orders and shopping activity.'),
        const SizedBox(height: 22),
        TextField(controller: user, decoration: const InputDecoration(labelText: 'Email or username', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder())),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : submit, child: busy ? const CircularProgressIndicator() : const Text('SIGN IN')),
      ] else ...[
        AnimatedBuilder(
          animation: _helloPulse,
          builder: (context, child) => Transform.scale(scale: 0.985 + (_helloPulse.value * .015), child: child),
          child: Container(
            padding: const EdgeInsets.all(19),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF302052), Color(0xFF7356A6), Color(0xFF9B72B7)]),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [BoxShadow(color: purple.withValues(alpha: .20), blurRadius: 20, offset: const Offset(0, 9))],
            ),
            child: Row(children: [
              Container(width: 60, height: 60, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .17), shape: BoxShape.circle, border: Border.all(color: Colors.white54)),
                child: Center(child: Text(displayName.trim().isEmpty ? 'G' : displayName.trim().substring(0, 1).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800)))),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Hii,', style: TextStyle(color: Colors.white70, fontSize: 14)),
                Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                if (email.isNotEmpty) Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                if (profileLoading) const Padding(padding: EdgeInsets.only(top: 4), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
              ])),
              IconButton(
                tooltip: 'Edit profile',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile'))),
                icon: const Icon(Icons.edit_rounded, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: .16)),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        const Padding(padding: EdgeInsets.only(left: 3, bottom: 10), child: Text('MY ACCOUNT', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w800, color: purple))),
        _menuTile(context, Icons.receipt_long_rounded, 'My Orders', 'Track, cancel and review your purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'My Orders', floatingActionButton: widget.ordersFloatingActionButton, appBar: widget.ordersAppBar)))),
        _menuTile(context, Icons.download_for_offline_rounded, 'Downloads', 'Your available digital purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Downloads')))),
        _menuTile(context, Icons.location_on_rounded, 'Saved Addresses', 'Manage delivery addresses', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Saved Addresses')))),
        _menuTile(context, Icons.person_rounded, 'Edit Profile', 'Update your name and contact details', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile')))),
        _menuTile(context, Icons.history_rounded, 'Recently Viewed', 'Continue browsing products you opened', widget.onRecentViewed),
        const SizedBox(height: 5),
        OutlinedButton.icon(
          onPressed: widget.onLogout,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('LOG OUT'),
          style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.redAccent), padding: const EdgeInsets.symmetric(vertical: 15)),
        ),
      ],
    ],
  );
}

class RecentlyViewedPage extends StatelessWidget {
  const RecentlyViewedPage({super.key, required this.products, required this.onOpen});
  final List<Map<String, dynamic>> products;
  final ValueChanged<Map<String, dynamic>> onOpen;
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recently Viewed')),
    body: products.isEmpty
      ? const Center(child: Text('Products you view will appear here.'))
      : GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .68, crossAxisSpacing: 11, mainAxisSpacing: 11),
          itemCount: products.length,
          itemBuilder: (context, index) {
            final item = products[index];
            final images = item['images'] is List ? item['images'] as List : const [];
            final image = images.isNotEmpty && images.first is Map ? (images.first['src'] ?? images.first['thumbnail'] ?? '').toString() : '';
            final prices = item['prices'] is Map ? item['prices'] as Map : const {};
            final raw = int.tryParse((prices['price'] ?? '').toString()) ?? 0;
            final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
            final amount = prices.isEmpty ? '' : '${prices['currency_symbol'] ?? '₹'}${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}';
            return Card(clipBehavior: Clip.antiAlias, child: InkWell(
              onTap: () => onOpen(item),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: SizedBox(width: double.infinity, child: image.isEmpty ? const Icon(Icons.shopping_bag_outlined, size: 42) : Image.network(image, fit: BoxFit.contain, cacheWidth: (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio / 2).round().clamp(200, 1200), gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 2), child: Text((item['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 2, 10, 10), child: Text(amount, style: const TextStyle(color: purple, fontWeight: FontWeight.w800))),
              ]),
            ));
          },
        ),
  );
}

, caseSensitive: false).hasMatch(mediaUrl);
          item['media_type'] = isVideo ? 'video' : 'image';
          item['media_url'] = mediaUrl;
          item['image_url'] = isVideo ? '' : mediaUrl;
          item['source_url'] = mediaUrl;
          return item;
        }).where((item) => item['active'] != false &&
            (item['media_url'] ?? '').toString().isNotEmpty).toList();
        final renderSpec = DesignerLayoutSpec.fromMap(settings.isEmpty ? config : {...config, ...settings});
        final height = renderSpec.height;
        final maxChildWidth = renderSpec.maxCrossAxisExtent ?? MediaQuery.of(context).size.width;
        // Width and viewport fraction are separate Designer controls:
        // width sizes the carousel shell; view_fraction sizes each slide.
        final carouselFraction = ((config['card_width'] ?? config['view_fraction']) as num?)
            ?.toDouble().clamp(.4, 1.0).toDouble() ?? .9;
        final childElevation = renderSpec.elevation;
        final intervalMs = ((settings['interval_ms'] ?? config['interval_ms'] ?? (((config['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000)) as num).toInt();
        final layout = (config['designer_component_type'] ?? config['type'] ?? '').toString();
        final bannerGrid = layout == 'banner_grid';
        final bannerGridLimit = ((config['limit'] as num?)?.toInt() ?? 8).clamp(1, 40);
        final bannerGridSlides = slides.take(bannerGridLimit).toList();
        final bannerStyle = layout == 'banner_list' || layout == 'banner_scroll';
        final bannerGridColumns = renderSpec.crossAxisCount;
        final bannerGridAspect = renderSpec.crossAspectRatio.clamp(.4, 3.0);
        // Keep the published Home grid identical to Designer preview. The
        // previous 1.2 multiplier inflated each row by 20%, creating large
        // blank bands between Shop The Look tiles after publish.
        final bannerGridContentWidth = (MediaQuery.of(context).size.width -
                sectionMargin.horizontal - paddingLeft - paddingRight)
            .clamp(40.0, MediaQuery.of(context).size.width).toDouble();
        final bannerGridCardHeight = designerBannerGridCardExtent(
          availableWidth: bannerGridContentWidth,
          crossAxisCount: bannerGridColumns,
          crossAxisSpacing: crossAxisGap,
          aspectRatio: bannerGridAspect,
        );
        final bannerGridRows = (bannerGridSlides.length / bannerGridColumns).ceil().clamp(1, 40);
        final bannerGridHeight = bannerGridCardHeight * bannerGridRows + mainAxisGap * (bannerGridRows - 1);
        final sectionWidthFactor = bannerGrid ? 1.0 : renderSpec.widthFactor;
        return Align(
          alignment: designerSectionAlignment(config['alignment']),
          child: Container(
            // For Banner Grid, Width controls the media inside each stable card,
            // not the whole section shell. Other Banner layouts keep section Width.
            width: ((MediaQuery.of(context).size.width - sectionMargin.horizontal)
                .clamp(0, MediaQuery.of(context).size.width).toDouble() * sectionWidthFactor),
            margin: sectionMargin,
            decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
            padding: EdgeInsets.fromLTRB(
              paddingLeft,
              padding,
              paddingRight,
              (config['padding_bottom'] as num?)?.toDouble() ?? 12,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
            bannerGrid
                ? SizedBox(
                    height: bannerGridHeight,
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: bannerGridSlides.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: bannerGridColumns,
                        crossAxisSpacing: crossAxisGap,
                        mainAxisSpacing: mainAxisGap,
                        childAspectRatio: bannerGridAspect,
                      ),
                      itemBuilder: (_, index) {
                        final slide = bannerGridSlides[index];
                        final url = (slide['image_url'] ?? slide['source_url'] ?? '').toString();
                        return LayoutBuilder(builder: (context, constraints) {
                          final mediaHeight = designerBannerGridChildExtent(
                            height,
                            constraints.maxHeight,
                          );
                          final mediaWidth = designerBannerGridChildWidth(
                            availableWidth: constraints.maxWidth,
                            mediaHeight: mediaHeight,
                            aspectRatio: bannerGridAspect,
                            widthFactor: renderSpec.widthFactor,
                            maxCrossAxisExtent: maxChildWidth,
                          );
                          final radius = renderSpec.borderRadius.clamp(0, 32).toDouble();
                          return Material(
                            color: _safeColor((config['card_background'] ?? config['tile_background'] ?? '#FFFFFF').toString()),
                            elevation: childElevation.clamp(0, 24).toDouble(),
                            shadowColor: Colors.black.withValues(alpha: .22),
                            borderRadius: BorderRadius.circular(radius),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openDesignerChildLink(slide),
                              child: Center(
                                // The card slot stays full-size. Height/Width only
                                // change the media viewport inside it, avoiding
                                // cropped image bottoms and unstable row geometry.
                                child: SizedBox(
                                  width: mediaWidth,
                                  height: mediaHeight,
                                  child: url.isEmpty
                                      ? const ColoredBox(color: Color(0xFFEDEAF2), child: Icon(Icons.image_outlined))
                                      : DesignerBannerMedia(
                                          url: url,
                                          mediaType: (slide['media_type'] ?? slide['type'] ?? 'image').toString(),
                                          fit: (slide['fit'] ?? config['image_fit'] ?? 'contain').toString(),
                                          autoplay: slide['autoplay'] == true || config['autoplay_video'] == true,
                                          loop: slide['loop'] != false,
                                        ),
                                ),
                              ),
                            ),
                          );
                        });
                      },
                    ),
                  )
                : bannerStyle
                ? LayoutBuilder(builder: (context, constraints) {
                    // Keep the published Banner Scroll child geometry identical
                    // to Designer preview: size from the inner content viewport,
                    // not the full device width (which ignores section margin/padding).
                    final childWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    // Banner List is a full vertical stack; Banner Scroll
                    // remains a bounded scroll viewport even when vertical.
                    final verticalList = layout == 'banner_list';
                    Widget buildBannerChild(Map<String, dynamic> slide) {
                      final url = (slide['image_url'] ?? slide['source_url'] ?? '').toString();
                      return SizedBox(
                        width: childWidth,
                        height: height.clamp(40, 500).toDouble(),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(renderSpec.borderRadius.clamp(0, 32).toDouble()),
                          child: InkWell(
                            onTap: () => _openDesignerChildLink(slide),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                url.isEmpty
                                    ? const ColoredBox(
                                        color: Color(0xFFEDEAF2),
                                        child: Icon(Icons.image_outlined),
                                      )
                                    : Image.network(
                                        url,
                                        fit: BoxFit.cover,
                                        cacheWidth: imageCacheWidth,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.broken_image_outlined),
                                      ),
                                if ((slide['title'] ?? '').toString().isNotEmpty)
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      color: Colors.black.withValues(alpha: .52),
                                      child: Text(
                                        slide['title'].toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: TextStyle(
                                          color: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                                          fontSize: (config['title_font_size'] as num?)?.toDouble() ?? 11,
                                          fontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                                              ? FontWeight.normal
                                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    if (verticalList) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: slides.asMap().entries.map((entry) => Padding(
                          padding: EdgeInsets.only(
                            bottom: entry.key == slides.length - 1 ? 0 : mainAxisGap,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: buildBannerChild(entry.value),
                          ),
                        )).toList(),
                      );
                    }
                    return SizedBox(
                      height: height.clamp(40, 500).toDouble(),
                      child: ListView.separated(
                        scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                        padding: EdgeInsets.zero,
                        itemCount: slides.length,
                        separatorBuilder: (_, __) => renderSpec.horizontal
                            ? SizedBox(width: crossAxisGap)
                            : SizedBox(height: mainAxisGap),
                        itemBuilder: (_, index) => buildBannerChild(slides[index]),
                      ),
                    );
                  })
                : LayoutBuilder(builder: (context, constraints) {
                    final carouselWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: carouselWidth,
                        height: height,
                        child: ArkDesignerBannerCarousel(
                          slides: slides,
                          height: height,
                          radius: renderSpec.borderRadius.clamp(0, 32).toDouble(),
                          autoplay: config['autoplay'] != false,
                          interval: Duration(milliseconds: intervalMs.clamp(1000, 30000)),
                          pauseOnInteraction: config['pause_on_interaction'] != false,
                          showDots: config['control'] != false && config['show_dots'] == true,
                          showArrows: config['control'] != false && config['show_arrows'] == true,
                          fade: config['transition'] == 'fade',
                          viewFraction: carouselFraction,
                          elevation: childElevation.clamp(0, 12).toDouble(),
                          titleAlignment: titleAlignment,
                          titleFontSize: (config['title_font_size'] as num?)?.toDouble() ?? 16,
                          titleFontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                              ? FontWeight.normal
                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                          titleColor: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                          onSlideTap: _openDesignerChildLink,
                        ),
                      ),
                    );
                  }),
              ]),
          ),
        );
      }

      // Inline Designer children are the newest published source of truth.
      // SQL slider data remains a fallback for older sections that have no
      // inline children yet.
      if (normalizedInline.isNotEmpty) {
        return renderCarousel(normalizedInline, section);
      }
      if (key.isNotEmpty) {
        final future = _sliderFutures.putIfAbsent(key, () => _loadDesignerSlider(key));
        return FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (context, snapshot) {
            final payload = snapshot.data ?? <String, dynamic>{};
            final slides = payload['slides'] is List
                ? (payload['slides'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                : <Map<String, dynamic>>[];
            final settings = payload['settings'] is Map ? Map<String, dynamic>.from(payload['settings'] as Map) : <String, dynamic>{};
            if (slides.isEmpty) return SizedBox(height: (config['height_px'] as num?)?.toDouble() ?? 180, child: const Center(child: CircularProgressIndicator()));
            return renderCarousel(slides, settings);
          },
        );
      }
      if ((config['image_url'] ?? '').toString().isNotEmpty) {
        return renderCarousel([
          {'image_url': config['image_url'], 'title': title},
        ], section);
      }
      return const SizedBox.shrink();
    }
    if (type == 'category_grid' || type.startsWith('category_')) {
      final layout = (config['category_layout'] ?? config['layout_variant'] ?? type).toString().toLowerCase();
      final parentId = (config['category_id'] as num?)?.toInt() ?? 0;
      var rows = storeCategories.where((category) {
        if (parentId <= 0) return true;
        final parent = (category['parent'] as num?)?.toInt() ?? 0;
        return parent == parentId;
      }).toList();
      final limit = (config['limit'] as num?)?.toInt() ?? layoutSpec.fixedGridViewCount;
      rows = rows.take(limit.clamp(1, 100)).toList();
      if (rows.isEmpty) return const SizedBox.shrink();
      final cardRadius = layoutSpec.borderRadius.clamp(0, 28).toDouble();
      final cardHeight = layoutSpec.height;
      final childWidthFactor = layoutSpec.widthFactor;
      final categoryCardWidth = layoutSpec.maxCrossAxisExtent ?? 180;
      final categoryAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final categoryRowExtent = (cardHeight * (.9 / categoryAspect)).clamp(40, 600).toDouble();
      final cards = rows.map((category) {
        final image = category['image'] is Map ? (category['image'] as Map)['src']?.toString() ?? '' : '';
        final card = ClipRRect(
          borderRadius: BorderRadius.circular(cardRadius),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: image.isNotEmpty
                  ? Image.network(image, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined)))
                  : const Center(child: Icon(Icons.category_outlined, size: 34)),
            ),
            Padding(
              padding: const EdgeInsets.all(7),
              child: Text(
                (category['name'] ?? '').toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        );
        return card;
      }).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          (config['padding_left'] as num?)?.toDouble() ?? 12,
          padding,
          (config['padding_right'] as num?)?.toDouble() ?? 12,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('list_tile'))
            Column(children: rows.map((category) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: category['image'] is Map && ((category['image'] as Map)['src'] ?? '').toString().isNotEmpty
                  ? SizedBox(width: 52, height: 52, child: Image.network((category['image'] as Map)['src'].toString(), fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true))
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            )).toList())
          else if (layout.contains('list'))
            Column(children: cards.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == cards.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: categoryCardWidth * childWidthFactor, height: cardHeight, child: entry.value),
              ),
            )).toList())
          else if (layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: cardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                    ? SizedBox(width: crossAxisGap)
                    : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => SizedBox(
                  width: categoryCardWidth * childWidthFactor,
                  height: cardHeight,
                  child: cards[index],
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cards.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
                mainAxisExtent: categoryRowExtent,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: categoryCardWidth);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(width: childWidth, height: categoryRowExtent, child: cards[index]),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }

    if (DesignerComponentCatalog.isNativeProductRole(type)) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      return _designerNativeProductRole(type, rows.first, config, layoutSpec);
    }

    if (type == 'product_grid' || type == 'product_carousel' || type.startsWith('product_')) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      final layout = (config['layout_variant'] ?? config['designer_component_type'] ?? type).toString().toLowerCase();
      final maxCardWidth = layoutSpec.maxCrossAxisExtent ?? 174;
      final cardHeight = layoutSpec.height;
      final productAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final productRowExtentBase = (cardHeight * (.66 / productAspect)).clamp(40, 700).toDouble();
      final requestedCardFraction = ((config['card_width'] ?? config['view_fraction']) as num?)?.toDouble() ?? .46;
      final cardFraction = requestedCardFraction.clamp(.32, .82).toDouble();
      final availableCardWidth = (MediaQuery.of(context).size.width -
          margin.horizontal - paddingLeft - paddingRight).clamp(0, MediaQuery.of(context).size.width).toDouble();
      final requestedCardWidth = (availableCardWidth * cardFraction).clamp(0, maxCardWidth).toDouble();
      final liveProductCardHeight = productCardPreviewHeight(config, cardHeight).clamp(72, 700).toDouble();
      final productRowExtent = productRowExtentBase > liveProductCardHeight
          ? productRowExtentBase : liveProductCardHeight;
      final cardRadius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
      final cardElevation = layoutSpec.elevation;
      // Grid, List and Carousel all receive the same component settings.
      final cards = rows.map((product) => SizedBox(
        width: requestedCardWidth,
        height: liveProductCardHeight,
        child: productCard(product, radius: cardRadius, elevation: cardElevation, settings: config),
      )).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          paddingLeft,
          padding,
          paddingRight,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('carousel') || layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: liveProductCardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                  ? SizedBox(width: crossAxisGap)
                  : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => cards[index],
              ),
            )
          else if (layout.contains('list'))
            Column(children: rows.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == rows.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: requestedCardWidth,
                  height: liveProductCardHeight,
                  child: productCard(entry.value, radius: cardRadius, elevation: cardElevation, settings: config),
                ),
              ),
            )).toList())
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: rows.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                mainAxisExtent: productRowExtent,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(
                    constraints.maxWidth,
                    fallbackMaxCrossAxisExtent: maxCardWidth,
                  ).clamp(0, requestedCardWidth).toDouble();
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: childWidth,
                      height: liveProductCardHeight,
                      child: productCard(rows[index], radius: cardRadius, elevation: cardElevation, settings: config),
                    ),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Color _safeColor(String value) {
    final raw = value.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16);
    return Color(parsed == null ? 0xFF202733 : (raw.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  Map<String, dynamic>? _floatingActionForPage(String pageKey) {
    final raw = designerConfig['floating_actions'];
    final globalAction = raw is Map && raw[pageKey] is Map
        ? Map<String, dynamic>.from(raw[pageKey] as Map)
        : <String, dynamic>{};
    final pageRegistry = designerConfig['pages'];
    final pageData = pageRegistry is Map ? pageRegistry[pageKey] : null;
    final pageAction = pageData is Map ? pageData['floating_actions'] : null;
    final action = <String, dynamic>{
      ...globalAction,
      if (pageAction is Map) ...Map<String, dynamic>.from(pageAction),
    };
    return action.isNotEmpty && action['enabled'] == true ? action : null;
  }

  Widget? _buildDesignerFloatingAction(String pageKey) {
    final action = _floatingActionForPage(pageKey);
    if (action == null) return null;
    final size = ((action['size'] as num?)?.toDouble() ?? 56).clamp(40.0, 76.0).toDouble();
    final right = ((action['margin_right'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0).toDouble();
    final bottom = ((action['margin_bottom'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0);
    final family = (action['icon_family'] ?? 'Material').toString();
    final iconName = (action['icon'] ?? 'add').toString();
    return Padding(
      padding: EdgeInsets.only(right: right, bottom: bottom),
      child: SizedBox(
        width: size,
        height: size,
        child: FloatingActionButton(
          heroTag: 'ark-designer-fab-$pageKey',
          tooltip: (action['tooltip'] ?? '').toString().trim().isEmpty
              ? 'Open action' : action['tooltip'].toString(),
          backgroundColor: _safeColor((action['background_color'] ?? '#5B3A9E').toString()),
          foregroundColor: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
          onPressed: () => _handleDesignerFloatingAction(action),
          child: DesignerNavIcons.icon(
            family, iconName,
            color: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
            size: size * .43,
          ),
        ),
      ),
    );
  }

  Future<void> _handleDesignerFloatingAction(Map<String, dynamic> action) async {
    final type = (action['link_type'] ?? 'in_app').toString();
    final target = (action['link_value'] ?? '').toString().trim();
    if (target.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a destination for this Floating Action Button in Designer Settings.')),
      );
      return;
    }
    if (type == 'chrome' || type == 'deeplink') {
      final uri = Uri.tryParse(target);
      final allowed = uri != null && uri.scheme.isNotEmpty &&
          (type == 'chrome'
              ? const ['http', 'https'].contains(uri.scheme.toLowerCase()) && uri.host.isNotEmpty
              : const ['http', 'https', 'ark', 'glowhit', 'mailto', 'tel'].contains(uri.scheme.toLowerCase()));
      if (!allowed) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This Floating Action Button link is invalid.')),
        );
        return;
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this link.')),
      );
      return;
    }

    final pageKey = target.replaceFirst(RegExp(r'^page:'), '').trim();
    switch (pageKey) {
      case 'home':
      case 'store':
        if (mounted) setState(() => tab = 0);
        return;
      case 'search':
        if (mounted) {
          setState(() => tab = 0);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
          });
        }
        return;
      case 'categories':
        if (mounted) setState(() => tab = 1);
        return;
      case 'wishlist':
        if (mounted) setState(() => tab = 2);
        return;
      case 'cart':
        if (mounted) setState(() => tab = 3);
        return;
      case 'account':
        if (mounted) setState(() => tab = 4);
        return;
      case 'orders':
        if (customerToken == null || customerToken!.isEmpty) {
          if (mounted) {
            setState(() => tab = 4);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Please sign in to view your orders.')),
            );
          }
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => CustomerSectionPage(
            token: customerToken!,
            section: 'My Orders',
            floatingActionButton: _buildDesignerFloatingAction('orders'),
          ),
        ));
        return;
      case 'notifications':
        await _openNotifications();
        return;
      case 'product':
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Open a product first to use its Product page action.')),
        );
        return;
      default:
        final pages = designerConfig['pages'];
        final pageData = pages is Map ? pages[pageKey] : null;
        if (pageData is! Map) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The selected Designer page was not found.')),
          );
          return;
        }
        final sections = pageData['sections'] is List
            ? (pageData['sections'] as List).whereType<Map>()
                .where((section) => section['visible'] != false)
                .map((section) => Map<String, dynamic>.from(section)).toList()
            : <Map<String, dynamic>>[];
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? pageKey).toString())),
            body: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: sections.map(_designerSection).toList(),
            ),
            floatingActionButton: _buildDesignerFloatingAction(pageKey),
            bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
          ),
        ));
    }
  }

  Widget _designerCatalog() {
    final activePageKey = searchFocusNode.hasFocus ? 'search' : 'home';
    final page = designerConfig['pages'] is Map ? (designerConfig['pages'] as Map)[activePageKey] : null;
    final sections = page is Map && page['sections'] is List
        ? (page['sections'] as List).whereType<Map>()
            .where((section) => section['visible'] != false)
            .map((section) => Map<String, dynamic>.from(section)).toList()
        : const <Map<String, dynamic>>[];
    final sectionWidgets = sections.map((section) => _designerSection(section, pageKey: activePageKey)).toList();
    final config = DesignerAppBarConfig(json: designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : const {});
    // The App Bar collapses its top action/logo row during Home scrolling,
    // while Search and Delivery Address remain visible as pinned rows.
    final statusInset = MediaQuery.paddingOf(context).top;
    final pinnedRowsHeight = statusInset + config.compactRenderHeight;
    final fullHeaderHeight = (statusInset + config.renderHeight)
        .clamp(pinnedRowsHeight, 280.0).toDouble();
    return RefreshIndicator(
      onRefresh: _loadDesignerConfig,
      child: CustomScrollView(
        key: const PageStorageKey<String>('glowhit-home-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _GlowHitPinnedSearchAddressHeaderDelegate(
              minHeight: pinnedRowsHeight,
              maxHeight: fullHeaderHeight,
              backgroundColor: DesignerAppBarConfig.color(config.backgroundColor),
              childBuilder: (progress) => _buildConfiguredAppBar(
                'home',
                collapseProgress: progress,
              ) ?? const SizedBox.shrink(),
            ),
          ),
          if (sectionWidgets.isNotEmpty)
            SliverList(delegate: SliverChildBuilderDelegate(
              (context, index) => sectionWidgets[index],
              childCount: sectionWidgets.length,
            )),
          if (sectionWidgets.isEmpty && !designerConfigLoading)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('No components on this page.'))),
          const SliverToBoxAdapter(child: SizedBox(height: 96)), // Scroll clearance for the bottom navigation and Floating Action Button.
        ],
      ),
    );
  }

  Widget catalog() => designerConfig['pages'] is Map && ((designerConfig['pages'] as Map)['home'] is Map) && (((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List)
      ? _designerCatalog()
      : Column(children: [
    Container(margin: const EdgeInsets.symmetric(horizontal: 16), padding: const EdgeInsets.all(18), width: double.infinity, decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF33205F), Color(0xFF92517F)]), borderRadius: BorderRadius.circular(18)), child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('THE EVERYDAY EDIT', style: TextStyle(color: Colors.white70, letterSpacing: 2, fontSize: 10)), SizedBox(height: 8), Text('Find your next\nfavourite thing.', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)), SizedBox(height: 8), Text('SHOP THE COLLECTION  →', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))])),
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(12), child: Row(children: [
      for (final item in [('For You','date',false),('Deals','date',true),('Top Rated','rating',false),('Featured','popularity',false)])
        Padding(padding: const EdgeInsets.only(right: 8), child: OutlinedButton(onPressed: () => load(order: item.$2, sale: item.$3), child: Text(item.$1))),
    ])),
    if (loading) const Expanded(child: SizedBox.shrink())
    else if (error != null) Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.cloud_off, size: 42, color: Colors.deepOrange), const SizedBox(height: 12), Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.deepOrange)), const SizedBox(height: 12), FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Retry'))]))))
    else if (products.isEmpty) const Expanded(child: Center(child: Text('No products found. Try another search.')))
    else Expanded(child: GridView.builder(padding: const EdgeInsets.fromLTRB(12, 0, 12, 18), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .66, crossAxisSpacing: 10, mainAxisSpacing: 10), itemCount: products.length, itemBuilder: (_, i) => productCard(products[i]))),
  ]);
  Future<void> _openNavigationItem(DesignerNavigationItem item, int index) async {
    if (!mounted) return;
    setState(() => selectedNavigationIndex = index);
    final link = item.link.toLowerCase();
    if (const ['home', 'store'].contains(link)) {
      setState(() => tab = 0);
      return;
    }
    if (link == 'categories') {
      setState(() => tab = 1);
      return;
    }
    if (link == 'wishlist') {
      setState(() => tab = 2);
      return;
    }
    if (link == 'cart') {
      setState(() => tab = 3);
      return;
    }
    if (link == 'account') {
      setState(() => tab = 4);
      return;
    }
    if (link == 'search') {
      setState(() => tab = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
      });
      return;
    }
    if (link == 'page') {
      final pageKey = item.linkValue.trim().replaceFirst(RegExp(r'^page:'), '');
      final pages = designerConfig['pages'];
      final pageData = pages is Map ? pages[pageKey] : null;
      if (pageKey.isEmpty || pageData is! Map) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This native Page key was not found in the published Designer Pages.')),
        );
        return;
      }
      final sections = pageData['sections'] is List
          ? (pageData['sections'] as List)
              .whereType<Map>()
              .where((section) => section['visible'] != false)
              .map((section) => Map<String, dynamic>.from(section))
              .toList()
          : <Map<String, dynamic>>[];
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? item.label).toString())),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: sections.map(_designerSection).toList(),
          ),
          floatingActionButton: _buildDesignerFloatingAction(pageKey),
          bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
        ),
      ));
      return;
    }
    if (link == 'orders') {
      if (customerToken == null || customerToken!.isEmpty) {
        setState(() => tab = 4);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please sign in to view your orders.')),
        );
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CustomerSectionPage(
          token: customerToken!, section: 'My Orders',
          floatingActionButton: _buildDesignerFloatingAction('orders'),
        ),
      ));
      return;
    }

    var target = item.linkValue.trim();
    if (target.isEmpty) {
      target = switch (link) {
        'bookings' => '$storeUrl/bookings/',
        'posts' => '$storeUrl/blog/',
        'contact_form_7' => '$storeUrl/contact/',
        _ => '',
      };
    }
    if (target.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Add a Page URL for "${item.label}" in Navigation Bar settings.')),
      );
      return;
    }
    final uri = Uri.tryParse(target.contains('://') ? target : '$storeUrl/${target.replaceFirst(RegExp(r'^/+'), '')}');
    if (uri == null || !const ['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This Navigation link is not a valid HTTP or HTTPS URL.')),
      );
      return;
    }
    if (link == 'page') {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open this page.')));
      }
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NavigationWebPage(title: item.label, url: uri.toString()),
    ));
  }

  Future<void> _openSearchPage({String initialQuery = '', bool startVoice = false}) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GlowHitSearchPage(
        customerToken: customerToken,
        initialQuery: initialQuery,
        startVoice: startVoice,
        onOpenProduct: (product) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailsPage(
            product: product,
            onAddToCart: () => _addToCart(product),
            onBuyNow: () => _buyNow(product),
            isWishlisted: wishlist.any((e) => e['id'] == product['id']),
            onWishlist: () => setState(() {
              wishlist.any((e) => e['id'] == product['id'])
                  ? wishlist.removeWhere((e) => e['id'] == product['id'])
                  : wishlist.add(product);
            }),
            appBar: _buildConfiguredAppBar('product'),
            floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
          )));
        },
      ),
    ));
  }

  PreferredSizeWidget? _buildConfiguredAppBar(String pageKey, {double collapseProgress = 0}) {
    final globalAppBar = designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : <String, dynamic>{};
    final registry = designerConfig['pages'];
    final pageData = registry is Map ? registry[pageKey] : null;
    final pageAppBar = pageData is Map ? pageData['app_bar'] : null;
    final rawAppBar = <String, dynamic>{
      ...globalAppBar,
      if (pageAppBar is Map) ...Map<String, dynamic>.from(pageAppBar),
    };
    rawAppBar['address_label'] = deliveryAddressLabel;
    final config = DesignerAppBarConfig(json: rawAppBar);
    if (!config.enabled || !config.visibleOn(pageKey)) return null;
    final topInset = MediaQuery.paddingOf(context).top;
    final statusBackground = DesignerAppBarConfig.color(config.statusBarBackground);
    final statusForegroundBrightness = config.statusBarIconBrightness == 'light' ? Brightness.light : Brightness.dark;
    final systemStyle = SystemUiOverlayStyle(
      statusBarColor: config.extendUnderStatusBar ? Colors.transparent : statusBackground,
      statusBarIconBrightness: statusForegroundBrightness,
      statusBarBrightness: config.statusBarIconBrightness == 'light' ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
    );
    final progress = collapseProgress.clamp(0.0, 1.0).toDouble();
    final renderedHeight = config.renderHeight -
        ((config.renderHeight - config.compactRenderHeight) * progress);
    return PreferredSize(
      preferredSize: Size.fromHeight(renderedHeight + topInset),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemStyle,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: topInset,
            child: Stack(fit: StackFit.expand, children: [
              if (config.extendUnderStatusBar && config.backgroundImageUrl.isNotEmpty)
                Image.network(config.backgroundImageUrl, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => ColoredBox(color: DesignerAppBarConfig.color(config.backgroundColor))),
              if (!config.extendUnderStatusBar || config.backgroundImageUrl.isEmpty)
                ColoredBox(color: config.extendUnderStatusBar ? DesignerAppBarConfig.color(config.backgroundColor) : statusBackground),
            ]),
          ),
          SizedBox(
            height: renderedHeight,
            child: DesignerAppBarView(
        config: config,
        collapseProgress: progress,
        pageKey: pageKey,
        cartCount: cartCount,
        searchController: searchController,
        searchFocusNode: searchFocusNode,
        onSearchSubmitted: (value) {
          _openSearchPage(initialQuery: value.trim());
        },
        onMenu: () => _openAppBarMenu(pageKey),
        onCart: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 3);
        },
        onSearch: () {
          _openSearchPage(initialQuery: searchController.text);
        },
        onVoiceSearch: () {
          _openSearchPage(initialQuery: searchController.text, startVoice: true);
        },
        onWishlist: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 2);
        },
        onRefresh: () { load(); _refreshCart(); _loadDesignerConfig(); },
        onLocation: () async {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          final result = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(
            builder: (_) => DeliveryAddressPage(
              api: woo,
              customerToken: customerToken,
              initialAddress: Map<String, dynamic>.from(selectedDeliveryAddress),
            ),
          ));
          if (result != null && result['cart'] is Map && mounted) {
            setState(() => liveCart = Map<String, dynamic>.from(result['cart'] as Map));
          }
          await _loadSelectedDeliveryAddress();
        },
        onCustomAction: (action) {
          if (_isNestedAppBarPage(pageKey) && (action['link_type'] ?? 'page') == 'page') Navigator.of(context).pop();
          _openAppBarCustomAction(action);
        },
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildDesignerBottomNavigation({String? pageKey}) {
    final registry = designerConfig['pages'];
    final pageData = pageKey != null && registry is Map ? registry[pageKey] : null;
    final pageNavigation = pageData is Map ? pageData['navigation_bar'] : null;
    final rawNavigation = pageNavigation is Map && pageNavigation.isNotEmpty
        ? pageNavigation
        : designerConfig['navigation_bar'];
    final config = DesignerNavigationConfig.fromJson(rawNavigation);
    final items = config.items.take(5).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final safeIndex = selectedNavigationIndex.clamp(0, items.length - 1);
    return BottomNavigationBar(
      currentIndex: safeIndex,
      onTap: (index) => _openNavigationItem(items[index], index),
      type: config.type == 'shifting' ? BottomNavigationBarType.shifting : BottomNavigationBarType.fixed,
      backgroundColor: navColorFromHex(config.backgroundColor),
      selectedItemColor: navColorFromHex(config.selectedColor, fallback: purple),
      unselectedItemColor: navColorFromHex(config.unselectedColor, fallback: Colors.grey),
      showSelectedLabels: config.showLabels,
      showUnselectedLabels: config.showLabels,
      elevation: config.elevation,
      items: items.map((item) {
        final isCart = item.link == 'cart';
        Widget withCartBadge(Widget child) {
          if (!isCart || cartCount <= 0) return child;
          return Badge(label: Text('$cartCount'), child: child);
        }
        return BottomNavigationBarItem(
          icon: withCartBadge(DesignerNavIcons.icon(item.iconFamily, item.iconName, color: navColorFromHex(item.iconColor))),
          activeIcon: withCartBadge(DesignerNavIcons.icon(item.activeIconFamily, item.activeIconName, color: navColorFromHex(item.activeIconColor))),
          label: item.label,
          backgroundColor: navColorFromHex(item.activeBackgroundColor),
        );
      }).toList(),
    );
  }

  Widget account() => AccountPanel(ordersAppBar: _buildConfiguredAppBar('orders'), onLogin: (token) { woo.setAccountToken(token); setState(() => customerToken = token); unawaited(_checkDesignerAdminAccess(force: true)); push.register(customerJwt: token); unawaited(_refreshCart()); unawaited(_loadSelectedDeliveryAddress()); unawaited(_refreshNotificationCount()); }, onLogout: () async { final token = customerToken; if (token != null) { try { await ArkCustomerApi(token).request('customer/logout', method: 'POST'); } catch (_) {} } woo.setAccountToken(null); try { await push.unlinkAccount(); } catch (_) {} final prefs = await SharedPreferences.getInstance(); await prefs.remove(ArkTenantScope.key('customer_session')); if (mounted) setState(() { customerToken = null; notificationCount = 0; }); }, token: customerToken, onRecentViewed: _openRecentlyViewed, ordersFloatingActionButton: _buildDesignerFloatingAction('orders'));
  @override Widget build(BuildContext context) {
    final titles = ['Shopping', 'Categories', 'Wishlist', 'Cart', 'Account'];
    Widget page;
    if (tab == 0) {
      page = catalog();
    } else if (tab == 1) {
      final sections = _publishedPageSections('categories').map((section) => _designerSection(section, pageKey: 'categories')).toList();
      page = ListView(children: [
        ...sections,
        if (sections.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Product categories are available from the store catalog.'))),
      ]);
    } else if (tab == 2) {
      final sections = _publishedPageSections('wishlist').map((section) => _designerSection(section, pageKey: 'wishlist')).toList();
      page = ListView(children: [
        ...sections,
        if (wishlist.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Your wishlist is empty')))
        else Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, childAspectRatio: .66, children: wishlist.map(productCard).toList())),
      ]);
    } else if (tab == 3) {
      page = _cartPage();
    } else {
      final sections = _publishedPageSections('account').map((section) => _designerSection(section, pageKey: 'account')).toList();
      page = Column(children: [
        ...sections,
        Expanded(child: account()),
      ]);
    }
    final currentPageKey = tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home') : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account';
    final configuredAppBar = _buildConfiguredAppBar(currentPageKey);
    final hasHomeDesignerSections = designerConfig['pages'] is Map &&
        (designerConfig['pages'] as Map)['home'] is Map &&
        ((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List;
    final useHomeSliverHeader = tab == 0 && hasHomeDesignerSections &&
        configuredAppBar != null;
    final PreferredSizeWidget? activeAppBar = configuredAppBar ??
        (shouldShowDefaultStoreAppBar(tab)
            ? AppBar(
                title: Text(titles[tab]),
                actions: [
                  IconButton(
                    tooltip: 'Notifications',
                    onPressed: _openNotifications,
                    icon: Stack(clipBehavior: Clip.none, children: [
                      const Icon(Icons.notifications_none_rounded),
                      if (notificationCount > 0)
                        Positioned(
                          right: -2,
                          top: -2,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                              border: Border.fromBorderSide(
                                BorderSide(color: Colors.white, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ],
              )
            : null);
    return PopScope<void>(
      canPop: tab == 0 && !searchFocusNode.hasFocus,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (searchFocusNode.hasFocus) {
          searchFocusNode.unfocus();
          return;
        }
        if (tab != 0) setState(() => tab = 0);
      },
      child: Scaffold(
      appBar: useHomeSliverHeader ? null : activeAppBar,
      body: SafeArea(top: false, child: page),
      floatingActionButton: _buildDesignerFloatingAction(
        tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home')
          : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account',
      ),
      bottomNavigationBar: _buildDesignerBottomNavigation()),
    );
  }
}

class AccountPanel extends StatefulWidget {
  const AccountPanel({super.key, required this.onLogin, required this.onLogout, required this.token, required this.onRecentViewed, this.ordersFloatingActionButton, this.ordersAppBar});
  final ValueChanged<String> onLogin;
  final VoidCallback onLogout;
  final VoidCallback onRecentViewed;
  final String? token;
  final Widget? ordersFloatingActionButton;
  final PreferredSizeWidget? ordersAppBar;
  @override State<AccountPanel> createState() => _AccountPanelState();
}

class _AccountPanelState extends State<AccountPanel> with SingleTickerProviderStateMixin {
  final user = TextEditingController();
  final pass = TextEditingController();
  bool busy = false, profileLoading = false;
  String? error;
  String displayName = 'Customer';
  String email = '';
  late final AnimationController _helloPulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900))..repeat(reverse: true);

  @override void initState() { super.initState(); if (widget.token != null) loadProfile(); }
  @override void didUpdateWidget(covariant AccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token && widget.token != null) loadProfile();
    if (widget.token == null) { displayName = 'Customer'; email = ''; }
  }
  @override void dispose() { user.dispose(); pass.dispose(); _helloPulse.dispose(); super.dispose(); }

  Future<void> loadProfile() async {
    final token = widget.token;
    if (token == null) return;
    setState(() => profileLoading = true);
    try {
      final value = await ArkCustomerApi(token).request('customer/me');
      if (!mounted || widget.token != token) return;
      if (value is Map) {
        final first = (value['first_name'] ?? '').toString().trim();
        final last = (value['last_name'] ?? '').toString().trim();
        final full = [first, last].where((v) => v.isNotEmpty).join(' ');
        final candidate = (value['display_name'] ?? '').toString().trim();
        setState(() {
          displayName = candidate.isNotEmpty ? candidate : (full.isNotEmpty ? full : 'Customer');
          email = (value['email'] ?? '').toString();
          profileLoading = false;
        });
      } else if (mounted) setState(() => profileLoading = false);
    } catch (_) {
      if (mounted) setState(() => profileLoading = false);
    }
  }

  Future<void> submit() async {
    setState(() { busy = true; error = null; });
    try {
      final token = await StoreApi.login(user.text, pass.text);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ArkTenantScope.key('customer_session'), token);
      widget.onLogin(token);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _menuTile(BuildContext context, IconData icon, String title, String subtitle, VoidCallback onTap) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .4))),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: Container(width: 45, height: 45, decoration: BoxDecoration(color: purple.withValues(alpha: .09), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: purple)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
        onTap: onTap,
      ),
    );
  }

  @override Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
    children: [
      if (widget.token == null) ...[
        const Text('Welcome back', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 7),
        const Text('Sign in to see your orders and shopping activity.'),
        const SizedBox(height: 22),
        TextField(controller: user, decoration: const InputDecoration(labelText: 'Email or username', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder())),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : submit, child: busy ? const CircularProgressIndicator() : const Text('SIGN IN')),
      ] else ...[
        AnimatedBuilder(
          animation: _helloPulse,
          builder: (context, child) => Transform.scale(scale: 0.985 + (_helloPulse.value * .015), child: child),
          child: Container(
            padding: const EdgeInsets.all(19),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF302052), Color(0xFF7356A6), Color(0xFF9B72B7)]),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [BoxShadow(color: purple.withValues(alpha: .20), blurRadius: 20, offset: const Offset(0, 9))],
            ),
            child: Row(children: [
              Container(width: 60, height: 60, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .17), shape: BoxShape.circle, border: Border.all(color: Colors.white54)),
                child: Center(child: Text(displayName.trim().isEmpty ? 'G' : displayName.trim().substring(0, 1).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800)))),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Hii,', style: TextStyle(color: Colors.white70, fontSize: 14)),
                Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                if (email.isNotEmpty) Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                if (profileLoading) const Padding(padding: EdgeInsets.only(top: 4), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
              ])),
              IconButton(
                tooltip: 'Edit profile',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile'))),
                icon: const Icon(Icons.edit_rounded, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: .16)),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        const Padding(padding: EdgeInsets.only(left: 3, bottom: 10), child: Text('MY ACCOUNT', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w800, color: purple))),
        _menuTile(context, Icons.receipt_long_rounded, 'My Orders', 'Track, cancel and review your purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'My Orders', floatingActionButton: widget.ordersFloatingActionButton, appBar: widget.ordersAppBar)))),
        _menuTile(context, Icons.download_for_offline_rounded, 'Downloads', 'Your available digital purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Downloads')))),
        _menuTile(context, Icons.location_on_rounded, 'Saved Addresses', 'Manage delivery addresses', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Saved Addresses')))),
        _menuTile(context, Icons.person_rounded, 'Edit Profile', 'Update your name and contact details', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile')))),
        _menuTile(context, Icons.history_rounded, 'Recently Viewed', 'Continue browsing products you opened', widget.onRecentViewed),
        const SizedBox(height: 5),
        OutlinedButton.icon(
          onPressed: widget.onLogout,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('LOG OUT'),
          style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.redAccent), padding: const EdgeInsets.symmetric(vertical: 15)),
        ),
      ],
    ],
  );
}

class RecentlyViewedPage extends StatelessWidget {
  const RecentlyViewedPage({super.key, required this.products, required this.onOpen});
  final List<Map<String, dynamic>> products;
  final ValueChanged<Map<String, dynamic>> onOpen;
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recently Viewed')),
    body: products.isEmpty
      ? const Center(child: Text('Products you view will appear here.'))
      : GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .68, crossAxisSpacing: 11, mainAxisSpacing: 11),
          itemCount: products.length,
          itemBuilder: (context, index) {
            final item = products[index];
            final images = item['images'] is List ? item['images'] as List : const [];
            final image = images.isNotEmpty && images.first is Map ? (images.first['src'] ?? images.first['thumbnail'] ?? '').toString() : '';
            final prices = item['prices'] is Map ? item['prices'] as Map : const {};
            final raw = int.tryParse((prices['price'] ?? '').toString()) ?? 0;
            final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
            final amount = prices.isEmpty ? '' : '${prices['currency_symbol'] ?? '₹'}${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}';
            return Card(clipBehavior: Clip.antiAlias, child: InkWell(
              onTap: () => onOpen(item),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: SizedBox(width: double.infinity, child: image.isEmpty ? const Icon(Icons.shopping_bag_outlined, size: 42) : Image.network(image, fit: BoxFit.contain, cacheWidth: (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio / 2).round().clamp(200, 1200), gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 2), child: Text((item['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 2, 10, 10), child: Text(amount, style: const TextStyle(color: purple, fontWeight: FontWeight.w800))),
              ]),
            ));
          },
        ),
  );
}

, caseSensitive: false).hasMatch(mediaUrl);
        item['media_type'] = isVideo ? 'video' : 'image';
        item['media_url'] = mediaUrl;
        item['image_url'] = isVideo ? '' : mediaUrl;
        item['source_url'] = mediaUrl;
        return item;
      }).where((slide) => slide['active'] != false &&
          (slide['media_url'] ?? '').toString().trim().isNotEmpty).toList();

      Widget renderCarousel(List<Map<String, dynamic>> slides, Map<String, dynamic> settings) {
        final renderSpec = DesignerLayoutSpec.fromMap(settings.isEmpty ? config : {...config, ...settings});
        final height = renderSpec.height;
        final maxChildWidth = renderSpec.maxCrossAxisExtent ?? MediaQuery.of(context).size.width;
        // Width and viewport fraction are separate Designer controls:
        // width sizes the carousel shell; view_fraction sizes each slide.
        final carouselFraction = ((config['card_width'] ?? config['view_fraction']) as num?)
            ?.toDouble().clamp(.4, 1.0).toDouble() ?? .9;
        final childElevation = renderSpec.elevation;
        final intervalMs = ((settings['interval_ms'] ?? config['interval_ms'] ?? (((config['autoplay_seconds'] as num?)?.toDouble() ?? 4) * 1000)) as num).toInt();
        final layout = (config['designer_component_type'] ?? config['type'] ?? '').toString();
        final bannerGrid = layout == 'banner_grid';
        final bannerGridLimit = ((config['limit'] as num?)?.toInt() ?? 8).clamp(1, 40);
        final bannerGridSlides = slides.take(bannerGridLimit).toList();
        final bannerStyle = layout == 'banner_list' || layout == 'banner_scroll';
        final bannerGridColumns = renderSpec.crossAxisCount;
        final bannerGridAspect = renderSpec.crossAspectRatio.clamp(.4, 3.0);
        // Keep the published Home grid identical to Designer preview. The
        // previous 1.2 multiplier inflated each row by 20%, creating large
        // blank bands between Shop The Look tiles after publish.
        final bannerGridContentWidth = (MediaQuery.of(context).size.width -
                sectionMargin.horizontal - paddingLeft - paddingRight)
            .clamp(40.0, MediaQuery.of(context).size.width).toDouble();
        final bannerGridCardHeight = designerBannerGridCardExtent(
          availableWidth: bannerGridContentWidth,
          crossAxisCount: bannerGridColumns,
          crossAxisSpacing: crossAxisGap,
          aspectRatio: bannerGridAspect,
        );
        final bannerGridRows = (bannerGridSlides.length / bannerGridColumns).ceil().clamp(1, 40);
        final bannerGridHeight = bannerGridCardHeight * bannerGridRows + mainAxisGap * (bannerGridRows - 1);
        final sectionWidthFactor = bannerGrid ? 1.0 : renderSpec.widthFactor;
        return Align(
          alignment: designerSectionAlignment(config['alignment']),
          child: Container(
            // For Banner Grid, Width controls the media inside each stable card,
            // not the whole section shell. Other Banner layouts keep section Width.
            width: ((MediaQuery.of(context).size.width - sectionMargin.horizontal)
                .clamp(0, MediaQuery.of(context).size.width).toDouble() * sectionWidthFactor),
            margin: sectionMargin,
            decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
            padding: EdgeInsets.fromLTRB(
              paddingLeft,
              padding,
              paddingRight,
              (config['padding_bottom'] as num?)?.toDouble() ?? 12,
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
            bannerGrid
                ? SizedBox(
                    height: bannerGridHeight,
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: bannerGridSlides.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: bannerGridColumns,
                        crossAxisSpacing: crossAxisGap,
                        mainAxisSpacing: mainAxisGap,
                        childAspectRatio: bannerGridAspect,
                      ),
                      itemBuilder: (_, index) {
                        final slide = bannerGridSlides[index];
                        final url = (slide['image_url'] ?? slide['source_url'] ?? '').toString();
                        return LayoutBuilder(builder: (context, constraints) {
                          final mediaHeight = designerBannerGridChildExtent(
                            height,
                            constraints.maxHeight,
                          );
                          final mediaWidth = designerBannerGridChildWidth(
                            availableWidth: constraints.maxWidth,
                            mediaHeight: mediaHeight,
                            aspectRatio: bannerGridAspect,
                            widthFactor: renderSpec.widthFactor,
                            maxCrossAxisExtent: maxChildWidth,
                          );
                          final radius = renderSpec.borderRadius.clamp(0, 32).toDouble();
                          return Material(
                            color: _safeColor((config['card_background'] ?? config['tile_background'] ?? '#FFFFFF').toString()),
                            elevation: childElevation.clamp(0, 24).toDouble(),
                            shadowColor: Colors.black.withValues(alpha: .22),
                            borderRadius: BorderRadius.circular(radius),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openDesignerChildLink(slide),
                              child: Center(
                                // The card slot stays full-size. Height/Width only
                                // change the media viewport inside it, avoiding
                                // cropped image bottoms and unstable row geometry.
                                child: SizedBox(
                                  width: mediaWidth,
                                  height: mediaHeight,
                                  child: url.isEmpty
                                      ? const ColoredBox(color: Color(0xFFEDEAF2), child: Icon(Icons.image_outlined))
                                      : DesignerBannerMedia(
                                          url: url,
                                          mediaType: (slide['media_type'] ?? slide['type'] ?? 'image').toString(),
                                          fit: (slide['fit'] ?? config['image_fit'] ?? 'contain').toString(),
                                          autoplay: slide['autoplay'] == true || config['autoplay_video'] == true,
                                          loop: slide['loop'] != false,
                                        ),
                                ),
                              ),
                            ),
                          );
                        });
                      },
                    ),
                  )
                : bannerStyle
                ? LayoutBuilder(builder: (context, constraints) {
                    // Keep the published Banner Scroll child geometry identical
                    // to Designer preview: size from the inner content viewport,
                    // not the full device width (which ignores section margin/padding).
                    final childWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    // Banner List is a full vertical stack; Banner Scroll
                    // remains a bounded scroll viewport even when vertical.
                    final verticalList = layout == 'banner_list';
                    Widget buildBannerChild(Map<String, dynamic> slide) {
                      final url = (slide['image_url'] ?? slide['source_url'] ?? '').toString();
                      return SizedBox(
                        width: childWidth,
                        height: height.clamp(40, 500).toDouble(),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(renderSpec.borderRadius.clamp(0, 32).toDouble()),
                          child: InkWell(
                            onTap: () => _openDesignerChildLink(slide),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                url.isEmpty
                                    ? const ColoredBox(
                                        color: Color(0xFFEDEAF2),
                                        child: Icon(Icons.image_outlined),
                                      )
                                    : Image.network(
                                        url,
                                        fit: BoxFit.cover,
                                        cacheWidth: imageCacheWidth,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, __, ___) =>
                                            const Icon(Icons.broken_image_outlined),
                                      ),
                                if ((slide['title'] ?? '').toString().isNotEmpty)
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                      color: Colors.black.withValues(alpha: .52),
                                      child: Text(
                                        slide['title'].toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: titleAlignment,
                                        style: TextStyle(
                                          color: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                                          fontSize: (config['title_font_size'] as num?)?.toDouble() ?? 11,
                                          fontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                                              ? FontWeight.normal
                                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    if (verticalList) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: slides.asMap().entries.map((entry) => Padding(
                          padding: EdgeInsets.only(
                            bottom: entry.key == slides.length - 1 ? 0 : mainAxisGap,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: buildBannerChild(entry.value),
                          ),
                        )).toList(),
                      );
                    }
                    return SizedBox(
                      height: height.clamp(40, 500).toDouble(),
                      child: ListView.separated(
                        scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                        padding: EdgeInsets.zero,
                        itemCount: slides.length,
                        separatorBuilder: (_, __) => renderSpec.horizontal
                            ? SizedBox(width: crossAxisGap)
                            : SizedBox(height: mainAxisGap),
                        itemBuilder: (_, index) => buildBannerChild(slides[index]),
                      ),
                    );
                  })
                : LayoutBuilder(builder: (context, constraints) {
                    final carouselWidth = renderSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: maxChildWidth);
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: carouselWidth,
                        height: height,
                        child: ArkDesignerBannerCarousel(
                          slides: slides,
                          height: height,
                          radius: renderSpec.borderRadius.clamp(0, 32).toDouble(),
                          autoplay: config['autoplay'] != false,
                          interval: Duration(milliseconds: intervalMs.clamp(1000, 30000)),
                          pauseOnInteraction: config['pause_on_interaction'] != false,
                          showDots: config['control'] != false && config['show_dots'] == true,
                          showArrows: config['control'] != false && config['show_arrows'] == true,
                          fade: config['transition'] == 'fade',
                          viewFraction: carouselFraction,
                          elevation: childElevation.clamp(0, 12).toDouble(),
                          titleAlignment: titleAlignment,
                          titleFontSize: (config['title_font_size'] as num?)?.toDouble() ?? 16,
                          titleFontWeight: (config['title_font_weight'] ?? 'bold') == 'normal'
                              ? FontWeight.normal
                              : (config['title_font_weight'] ?? 'bold') == 'medium' ? FontWeight.w500 : FontWeight.bold,
                          titleColor: _safeColor((config['title_color'] ?? '#FFFFFF').toString()),
                          onSlideTap: _openDesignerChildLink,
                        ),
                      ),
                    );
                  }),
              ]),
          ),
        );
      }

      // Inline Designer children are the newest published source of truth.
      // SQL slider data remains a fallback for older sections that have no
      // inline children yet.
      if (normalizedInline.isNotEmpty) {
        return renderCarousel(normalizedInline, section);
      }
      if (key.isNotEmpty) {
        final future = _sliderFutures.putIfAbsent(key, () => _loadDesignerSlider(key));
        return FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (context, snapshot) {
            final payload = snapshot.data ?? <String, dynamic>{};
            final slides = payload['slides'] is List
                ? (payload['slides'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                : <Map<String, dynamic>>[];
            final settings = payload['settings'] is Map ? Map<String, dynamic>.from(payload['settings'] as Map) : <String, dynamic>{};
            if (slides.isEmpty) return SizedBox(height: (config['height_px'] as num?)?.toDouble() ?? 180, child: const Center(child: CircularProgressIndicator()));
            return renderCarousel(slides, settings);
          },
        );
      }
      if ((config['image_url'] ?? '').toString().isNotEmpty) {
        return renderCarousel([
          {'image_url': config['image_url'], 'title': title},
        ], section);
      }
      return const SizedBox.shrink();
    }
    if (type == 'category_grid' || type.startsWith('category_')) {
      final layout = (config['category_layout'] ?? config['layout_variant'] ?? type).toString().toLowerCase();
      final parentId = (config['category_id'] as num?)?.toInt() ?? 0;
      var rows = storeCategories.where((category) {
        if (parentId <= 0) return true;
        final parent = (category['parent'] as num?)?.toInt() ?? 0;
        return parent == parentId;
      }).toList();
      final limit = (config['limit'] as num?)?.toInt() ?? layoutSpec.fixedGridViewCount;
      rows = rows.take(limit.clamp(1, 100)).toList();
      if (rows.isEmpty) return const SizedBox.shrink();
      final cardRadius = layoutSpec.borderRadius.clamp(0, 28).toDouble();
      final cardHeight = layoutSpec.height;
      final childWidthFactor = layoutSpec.widthFactor;
      final categoryCardWidth = layoutSpec.maxCrossAxisExtent ?? 180;
      final categoryAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final categoryRowExtent = (cardHeight * (.9 / categoryAspect)).clamp(40, 600).toDouble();
      final cards = rows.map((category) {
        final image = category['image'] is Map ? (category['image'] as Map)['src']?.toString() ?? '' : '';
        final card = ClipRRect(
          borderRadius: BorderRadius.circular(cardRadius),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: image.isNotEmpty
                  ? Image.network(image, fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.category_outlined)))
                  : const Center(child: Icon(Icons.category_outlined, size: 34)),
            ),
            Padding(
              padding: const EdgeInsets.all(7),
              child: Text(
                (category['name'] ?? '').toString(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ]),
        );
        return card;
      }).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          (config['padding_left'] as num?)?.toDouble() ?? 12,
          padding,
          (config['padding_right'] as num?)?.toDouble() ?? 12,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('list_tile'))
            Column(children: rows.map((category) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: category['image'] is Map && ((category['image'] as Map)['src'] ?? '').toString().isNotEmpty
                  ? SizedBox(width: 52, height: 52, child: Image.network((category['image'] as Map)['src'].toString(), fit: BoxFit.cover, cacheWidth: imageCacheWidth, gaplessPlayback: true))
                  : const Icon(Icons.category_outlined),
              title: Text((category['name'] ?? '').toString()),
            )).toList())
          else if (layout.contains('list'))
            Column(children: cards.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == cards.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: categoryCardWidth * childWidthFactor, height: cardHeight, child: entry.value),
              ),
            )).toList())
          else if (layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: cardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                    ? SizedBox(width: crossAxisGap)
                    : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => SizedBox(
                  width: categoryCardWidth * childWidthFactor,
                  height: cardHeight,
                  child: cards[index],
                ),
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cards.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
                mainAxisExtent: categoryRowExtent,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(constraints.maxWidth, fallbackMaxCrossAxisExtent: categoryCardWidth);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(width: childWidth, height: categoryRowExtent, child: cards[index]),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }

    if (DesignerComponentCatalog.isNativeProductRole(type)) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      return _designerNativeProductRole(type, rows.first, config, layoutSpec);
    }

    if (type == 'product_grid' || type == 'product_carousel' || type.startsWith('product_')) {
      final rows = _designerProducts(config);
      if (rows.isEmpty) return const SizedBox.shrink();
      final layout = (config['layout_variant'] ?? config['designer_component_type'] ?? type).toString().toLowerCase();
      final maxCardWidth = layoutSpec.maxCrossAxisExtent ?? 174;
      final cardHeight = layoutSpec.height;
      final productAspect = layoutSpec.crossAspectRatio.clamp(.4, 2.5);
      final productRowExtentBase = (cardHeight * (.66 / productAspect)).clamp(40, 700).toDouble();
      final requestedCardFraction = ((config['card_width'] ?? config['view_fraction']) as num?)?.toDouble() ?? .46;
      final cardFraction = requestedCardFraction.clamp(.32, .82).toDouble();
      final availableCardWidth = (MediaQuery.of(context).size.width -
          margin.horizontal - paddingLeft - paddingRight).clamp(0, MediaQuery.of(context).size.width).toDouble();
      final requestedCardWidth = (availableCardWidth * cardFraction).clamp(0, maxCardWidth).toDouble();
      final liveProductCardHeight = productCardPreviewHeight(config, cardHeight).clamp(72, 700).toDouble();
      final productRowExtent = productRowExtentBase > liveProductCardHeight
          ? productRowExtentBase : liveProductCardHeight;
      final cardRadius = layoutSpec.borderRadius.clamp(0, 32).toDouble();
      final cardElevation = layoutSpec.elevation;
      // Grid, List and Carousel all receive the same component settings.
      final cards = rows.map((product) => SizedBox(
        width: requestedCardWidth,
        height: liveProductCardHeight,
        child: productCard(product, radius: cardRadius, elevation: cardElevation, settings: config),
      )).toList();
      return Align(
        alignment: designerSectionAlignment(config['alignment']),
        child: Container(
          width: ((MediaQuery.of(context).size.width - margin.horizontal).clamp(0, MediaQuery.of(context).size.width).toDouble() * layoutSpec.widthFactor),
          margin: margin,
        decoration: BoxDecoration(
          color: backgroundImageUrl.isNotEmpty || background == 'transparent' ? null : _safeColor(background),
          image: backgroundImageUrl.isNotEmpty
              ? DecorationImage(image: ResizeImage(NetworkImage(backgroundImageUrl), width: imageCacheWidth), fit: _designerBackgroundFit(config['background_image_fit']), alignment: _designerBackgroundAlignment(config['background_image_alignment']))
              : null,
        ),
        padding: EdgeInsets.fromLTRB(
          paddingLeft,
          padding,
          paddingRight,
          (config['padding_bottom'] as num?)?.toDouble() ?? 12,
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showTitle || (countdownEnabled && countdownExpiry != null)) buildSectionHeading(),
          if (layout.contains('carousel') || layout.contains('slider') || layout.contains('scroll'))
            SizedBox(
              height: liveProductCardHeight,
              child: ListView.separated(
                scrollDirection: layoutSpec.horizontal ? Axis.horizontal : Axis.vertical,
                itemCount: cards.length,
                separatorBuilder: (_, __) => layoutSpec.horizontal
                  ? SizedBox(width: crossAxisGap)
                  : SizedBox(height: mainAxisGap),
                itemBuilder: (_, index) => cards[index],
              ),
            )
          else if (layout.contains('list'))
            Column(children: rows.asMap().entries.map((entry) => Padding(
              padding: EdgeInsets.only(bottom: entry.key == rows.length - 1 ? 0 : mainAxisGap),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: requestedCardWidth,
                  height: liveProductCardHeight,
                  child: productCard(entry.value, radius: cardRadius, elevation: cardElevation, settings: config),
                ),
              ),
            )).toList())
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: rows.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: layoutSpec.crossAxisCount,
                mainAxisExtent: productRowExtent,
                crossAxisSpacing: crossAxisGap,
                mainAxisSpacing: mainAxisGap,
              ),
              itemBuilder: (_, index) => LayoutBuilder(
                builder: (context, constraints) {
                  final childWidth = layoutSpec.childTileWidthFor(
                    constraints.maxWidth,
                    fallbackMaxCrossAxisExtent: maxCardWidth,
                  ).clamp(0, requestedCardWidth).toDouble();
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: childWidth,
                      height: liveProductCardHeight,
                      child: productCard(rows[index], radius: cardRadius, elevation: cardElevation, settings: config),
                    ),
                  );
                },
              ),
            ),
        ]),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  Color _safeColor(String value) {
    final raw = value.replaceFirst('#', '');
    final parsed = int.tryParse(raw, radix: 16);
    return Color(parsed == null ? 0xFF202733 : (raw.length == 6 ? 0xFF000000 | parsed : parsed));
  }

  Map<String, dynamic>? _floatingActionForPage(String pageKey) {
    final raw = designerConfig['floating_actions'];
    final globalAction = raw is Map && raw[pageKey] is Map
        ? Map<String, dynamic>.from(raw[pageKey] as Map)
        : <String, dynamic>{};
    final pageRegistry = designerConfig['pages'];
    final pageData = pageRegistry is Map ? pageRegistry[pageKey] : null;
    final pageAction = pageData is Map ? pageData['floating_actions'] : null;
    final action = <String, dynamic>{
      ...globalAction,
      if (pageAction is Map) ...Map<String, dynamic>.from(pageAction),
    };
    return action.isNotEmpty && action['enabled'] == true ? action : null;
  }

  Widget? _buildDesignerFloatingAction(String pageKey) {
    final action = _floatingActionForPage(pageKey);
    if (action == null) return null;
    final size = ((action['size'] as num?)?.toDouble() ?? 56).clamp(40.0, 76.0).toDouble();
    final right = ((action['margin_right'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0).toDouble();
    final bottom = ((action['margin_bottom'] as num?)?.toDouble() ?? 16).clamp(0.0, 120.0);
    final family = (action['icon_family'] ?? 'Material').toString();
    final iconName = (action['icon'] ?? 'add').toString();
    return Padding(
      padding: EdgeInsets.only(right: right, bottom: bottom),
      child: SizedBox(
        width: size,
        height: size,
        child: FloatingActionButton(
          heroTag: 'ark-designer-fab-$pageKey',
          tooltip: (action['tooltip'] ?? '').toString().trim().isEmpty
              ? 'Open action' : action['tooltip'].toString(),
          backgroundColor: _safeColor((action['background_color'] ?? '#5B3A9E').toString()),
          foregroundColor: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
          onPressed: () => _handleDesignerFloatingAction(action),
          child: DesignerNavIcons.icon(
            family, iconName,
            color: _safeColor((action['icon_color'] ?? '#FFFFFF').toString()),
            size: size * .43,
          ),
        ),
      ),
    );
  }

  Future<void> _handleDesignerFloatingAction(Map<String, dynamic> action) async {
    final type = (action['link_type'] ?? 'in_app').toString();
    final target = (action['link_value'] ?? '').toString().trim();
    if (target.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a destination for this Floating Action Button in Designer Settings.')),
      );
      return;
    }
    if (type == 'chrome' || type == 'deeplink') {
      final uri = Uri.tryParse(target);
      final allowed = uri != null && uri.scheme.isNotEmpty &&
          (type == 'chrome'
              ? const ['http', 'https'].contains(uri.scheme.toLowerCase()) && uri.host.isNotEmpty
              : const ['http', 'https', 'ark', 'glowhit', 'mailto', 'tel'].contains(uri.scheme.toLowerCase()));
      if (!allowed) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This Floating Action Button link is invalid.')),
        );
        return;
      }
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open this link.')),
      );
      return;
    }

    final pageKey = target.replaceFirst(RegExp(r'^page:'), '').trim();
    switch (pageKey) {
      case 'home':
      case 'store':
        if (mounted) setState(() => tab = 0);
        return;
      case 'search':
        if (mounted) {
          setState(() => tab = 0);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
          });
        }
        return;
      case 'categories':
        if (mounted) setState(() => tab = 1);
        return;
      case 'wishlist':
        if (mounted) setState(() => tab = 2);
        return;
      case 'cart':
        if (mounted) setState(() => tab = 3);
        return;
      case 'account':
        if (mounted) setState(() => tab = 4);
        return;
      case 'orders':
        if (customerToken == null || customerToken!.isEmpty) {
          if (mounted) {
            setState(() => tab = 4);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Please sign in to view your orders.')),
            );
          }
          return;
        }
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => CustomerSectionPage(
            token: customerToken!,
            section: 'My Orders',
            floatingActionButton: _buildDesignerFloatingAction('orders'),
          ),
        ));
        return;
      case 'notifications':
        await _openNotifications();
        return;
      case 'product':
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Open a product first to use its Product page action.')),
        );
        return;
      default:
        final pages = designerConfig['pages'];
        final pageData = pages is Map ? pages[pageKey] : null;
        if (pageData is! Map) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('The selected Designer page was not found.')),
          );
          return;
        }
        final sections = pageData['sections'] is List
            ? (pageData['sections'] as List).whereType<Map>()
                .where((section) => section['visible'] != false)
                .map((section) => Map<String, dynamic>.from(section)).toList()
            : <Map<String, dynamic>>[];
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? pageKey).toString())),
            body: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: sections.map(_designerSection).toList(),
            ),
            floatingActionButton: _buildDesignerFloatingAction(pageKey),
            bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
          ),
        ));
    }
  }

  Widget _designerCatalog() {
    final activePageKey = searchFocusNode.hasFocus ? 'search' : 'home';
    final page = designerConfig['pages'] is Map ? (designerConfig['pages'] as Map)[activePageKey] : null;
    final sections = page is Map && page['sections'] is List
        ? (page['sections'] as List).whereType<Map>()
            .where((section) => section['visible'] != false)
            .map((section) => Map<String, dynamic>.from(section)).toList()
        : const <Map<String, dynamic>>[];
    final sectionWidgets = sections.map((section) => _designerSection(section, pageKey: activePageKey)).toList();
    final config = DesignerAppBarConfig(json: designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : const {});
    // The App Bar collapses its top action/logo row during Home scrolling,
    // while Search and Delivery Address remain visible as pinned rows.
    final statusInset = MediaQuery.paddingOf(context).top;
    final pinnedRowsHeight = statusInset + config.compactRenderHeight;
    final fullHeaderHeight = (statusInset + config.renderHeight)
        .clamp(pinnedRowsHeight, 280.0).toDouble();
    return RefreshIndicator(
      onRefresh: _loadDesignerConfig,
      child: CustomScrollView(
        key: const PageStorageKey<String>('glowhit-home-scroll'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _GlowHitPinnedSearchAddressHeaderDelegate(
              minHeight: pinnedRowsHeight,
              maxHeight: fullHeaderHeight,
              backgroundColor: DesignerAppBarConfig.color(config.backgroundColor),
              childBuilder: (progress) => _buildConfiguredAppBar(
                'home',
                collapseProgress: progress,
              ) ?? const SizedBox.shrink(),
            ),
          ),
          if (sectionWidgets.isNotEmpty)
            SliverList(delegate: SliverChildBuilderDelegate(
              (context, index) => sectionWidgets[index],
              childCount: sectionWidgets.length,
            )),
          if (sectionWidgets.isEmpty && !designerConfigLoading)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('No components on this page.'))),
          const SliverToBoxAdapter(child: SizedBox(height: 96)), // Scroll clearance for the bottom navigation and Floating Action Button.
        ],
      ),
    );
  }

  Widget catalog() => designerConfig['pages'] is Map && ((designerConfig['pages'] as Map)['home'] is Map) && (((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List)
      ? _designerCatalog()
      : Column(children: [
    Container(margin: const EdgeInsets.symmetric(horizontal: 16), padding: const EdgeInsets.all(18), width: double.infinity, decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF33205F), Color(0xFF92517F)]), borderRadius: BorderRadius.circular(18)), child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('THE EVERYDAY EDIT', style: TextStyle(color: Colors.white70, letterSpacing: 2, fontSize: 10)), SizedBox(height: 8), Text('Find your next\nfavourite thing.', style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w700)), SizedBox(height: 8), Text('SHOP THE COLLECTION  →', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))])),
    SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(12), child: Row(children: [
      for (final item in [('For You','date',false),('Deals','date',true),('Top Rated','rating',false),('Featured','popularity',false)])
        Padding(padding: const EdgeInsets.only(right: 8), child: OutlinedButton(onPressed: () => load(order: item.$2, sale: item.$3), child: Text(item.$1))),
    ])),
    if (loading) const Expanded(child: SizedBox.shrink())
    else if (error != null) Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.cloud_off, size: 42, color: Colors.deepOrange), const SizedBox(height: 12), Text(error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.deepOrange)), const SizedBox(height: 12), FilledButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: const Text('Retry'))]))))
    else if (products.isEmpty) const Expanded(child: Center(child: Text('No products found. Try another search.')))
    else Expanded(child: GridView.builder(padding: const EdgeInsets.fromLTRB(12, 0, 12, 18), gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .66, crossAxisSpacing: 10, mainAxisSpacing: 10), itemCount: products.length, itemBuilder: (_, i) => productCard(products[i]))),
  ]);
  Future<void> _openNavigationItem(DesignerNavigationItem item, int index) async {
    if (!mounted) return;
    setState(() => selectedNavigationIndex = index);
    final link = item.link.toLowerCase();
    if (const ['home', 'store'].contains(link)) {
      setState(() => tab = 0);
      return;
    }
    if (link == 'categories') {
      setState(() => tab = 1);
      return;
    }
    if (link == 'wishlist') {
      setState(() => tab = 2);
      return;
    }
    if (link == 'cart') {
      setState(() => tab = 3);
      return;
    }
    if (link == 'account') {
      setState(() => tab = 4);
      return;
    }
    if (link == 'search') {
      setState(() => tab = 0);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) FocusScope.of(context).requestFocus(searchFocusNode);
      });
      return;
    }
    if (link == 'page') {
      final pageKey = item.linkValue.trim().replaceFirst(RegExp(r'^page:'), '');
      final pages = designerConfig['pages'];
      final pageData = pages is Map ? pages[pageKey] : null;
      if (pageKey.isEmpty || pageData is! Map) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This native Page key was not found in the published Designer Pages.')),
        );
        return;
      }
      final sections = pageData['sections'] is List
          ? (pageData['sections'] as List)
              .whereType<Map>()
              .where((section) => section['visible'] != false)
              .map((section) => Map<String, dynamic>.from(section))
              .toList()
          : <Map<String, dynamic>>[];
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: _buildConfiguredAppBar(pageKey) ?? AppBar(title: Text((pageData['title'] ?? item.label).toString())),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: sections.map(_designerSection).toList(),
          ),
          floatingActionButton: _buildDesignerFloatingAction(pageKey),
          bottomNavigationBar: _buildDesignerBottomNavigation(pageKey: pageKey),
        ),
      ));
      return;
    }
    if (link == 'orders') {
      if (customerToken == null || customerToken!.isEmpty) {
        setState(() => tab = 4);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please sign in to view your orders.')),
        );
        return;
      }
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => CustomerSectionPage(
          token: customerToken!, section: 'My Orders',
          floatingActionButton: _buildDesignerFloatingAction('orders'),
        ),
      ));
      return;
    }

    var target = item.linkValue.trim();
    if (target.isEmpty) {
      target = switch (link) {
        'bookings' => '$storeUrl/bookings/',
        'posts' => '$storeUrl/blog/',
        'contact_form_7' => '$storeUrl/contact/',
        _ => '',
      };
    }
    if (target.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Add a Page URL for "${item.label}" in Navigation Bar settings.')),
      );
      return;
    }
    final uri = Uri.tryParse(target.contains('://') ? target : '$storeUrl/${target.replaceFirst(RegExp(r'^/+'), '')}');
    if (uri == null || !const ['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This Navigation link is not a valid HTTP or HTTPS URL.')),
      );
      return;
    }
    if (link == 'page') {
      final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not open this page.')));
      }
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => NavigationWebPage(title: item.label, url: uri.toString()),
    ));
  }

  Future<void> _openSearchPage({String initialQuery = '', bool startVoice = false}) async {
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => GlowHitSearchPage(
        customerToken: customerToken,
        initialQuery: initialQuery,
        startVoice: startVoice,
        onOpenProduct: (product) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailsPage(
            product: product,
            onAddToCart: () => _addToCart(product),
            onBuyNow: () => _buyNow(product),
            isWishlisted: wishlist.any((e) => e['id'] == product['id']),
            onWishlist: () => setState(() {
              wishlist.any((e) => e['id'] == product['id'])
                  ? wishlist.removeWhere((e) => e['id'] == product['id'])
                  : wishlist.add(product);
            }),
            appBar: _buildConfiguredAppBar('product'),
            floatingActionButton: _buildDesignerFloatingAction('product'), designerSections: _publishedProductSections(), onPromoProductTap: _openAdsProduct, loadProductAdsFeed: _loadProductAdsFeed,
          )));
        },
      ),
    ));
  }

  PreferredSizeWidget? _buildConfiguredAppBar(String pageKey, {double collapseProgress = 0}) {
    final globalAppBar = designerConfig['app_bar'] is Map
        ? Map<String, dynamic>.from(designerConfig['app_bar'] as Map)
        : <String, dynamic>{};
    final registry = designerConfig['pages'];
    final pageData = registry is Map ? registry[pageKey] : null;
    final pageAppBar = pageData is Map ? pageData['app_bar'] : null;
    final rawAppBar = <String, dynamic>{
      ...globalAppBar,
      if (pageAppBar is Map) ...Map<String, dynamic>.from(pageAppBar),
    };
    rawAppBar['address_label'] = deliveryAddressLabel;
    final config = DesignerAppBarConfig(json: rawAppBar);
    if (!config.enabled || !config.visibleOn(pageKey)) return null;
    final topInset = MediaQuery.paddingOf(context).top;
    final statusBackground = DesignerAppBarConfig.color(config.statusBarBackground);
    final statusForegroundBrightness = config.statusBarIconBrightness == 'light' ? Brightness.light : Brightness.dark;
    final systemStyle = SystemUiOverlayStyle(
      statusBarColor: config.extendUnderStatusBar ? Colors.transparent : statusBackground,
      statusBarIconBrightness: statusForegroundBrightness,
      statusBarBrightness: config.statusBarIconBrightness == 'light' ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
    );
    final progress = collapseProgress.clamp(0.0, 1.0).toDouble();
    final renderedHeight = config.renderHeight -
        ((config.renderHeight - config.compactRenderHeight) * progress);
    return PreferredSize(
      preferredSize: Size.fromHeight(renderedHeight + topInset),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemStyle,
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: topInset,
            child: Stack(fit: StackFit.expand, children: [
              if (config.extendUnderStatusBar && config.backgroundImageUrl.isNotEmpty)
                Image.network(config.backgroundImageUrl, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => ColoredBox(color: DesignerAppBarConfig.color(config.backgroundColor))),
              if (!config.extendUnderStatusBar || config.backgroundImageUrl.isEmpty)
                ColoredBox(color: config.extendUnderStatusBar ? DesignerAppBarConfig.color(config.backgroundColor) : statusBackground),
            ]),
          ),
          SizedBox(
            height: renderedHeight,
            child: DesignerAppBarView(
        config: config,
        collapseProgress: progress,
        pageKey: pageKey,
        cartCount: cartCount,
        searchController: searchController,
        searchFocusNode: searchFocusNode,
        onSearchSubmitted: (value) {
          _openSearchPage(initialQuery: value.trim());
        },
        onMenu: () => _openAppBarMenu(pageKey),
        onCart: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 3);
        },
        onSearch: () {
          _openSearchPage(initialQuery: searchController.text);
        },
        onVoiceSearch: () {
          _openSearchPage(initialQuery: searchController.text, startVoice: true);
        },
        onWishlist: () {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          setState(() => tab = 2);
        },
        onRefresh: () { load(); _refreshCart(); _loadDesignerConfig(); },
        onLocation: () async {
          if (_isNestedAppBarPage(pageKey)) Navigator.of(context).pop();
          final result = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(
            builder: (_) => DeliveryAddressPage(
              api: woo,
              customerToken: customerToken,
              initialAddress: Map<String, dynamic>.from(selectedDeliveryAddress),
            ),
          ));
          if (result != null && result['cart'] is Map && mounted) {
            setState(() => liveCart = Map<String, dynamic>.from(result['cart'] as Map));
          }
          await _loadSelectedDeliveryAddress();
        },
        onCustomAction: (action) {
          if (_isNestedAppBarPage(pageKey) && (action['link_type'] ?? 'page') == 'page') Navigator.of(context).pop();
          _openAppBarCustomAction(action);
        },
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildDesignerBottomNavigation({String? pageKey}) {
    final registry = designerConfig['pages'];
    final pageData = pageKey != null && registry is Map ? registry[pageKey] : null;
    final pageNavigation = pageData is Map ? pageData['navigation_bar'] : null;
    final rawNavigation = pageNavigation is Map && pageNavigation.isNotEmpty
        ? pageNavigation
        : designerConfig['navigation_bar'];
    final config = DesignerNavigationConfig.fromJson(rawNavigation);
    final items = config.items.take(5).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final safeIndex = selectedNavigationIndex.clamp(0, items.length - 1);
    return BottomNavigationBar(
      currentIndex: safeIndex,
      onTap: (index) => _openNavigationItem(items[index], index),
      type: config.type == 'shifting' ? BottomNavigationBarType.shifting : BottomNavigationBarType.fixed,
      backgroundColor: navColorFromHex(config.backgroundColor),
      selectedItemColor: navColorFromHex(config.selectedColor, fallback: purple),
      unselectedItemColor: navColorFromHex(config.unselectedColor, fallback: Colors.grey),
      showSelectedLabels: config.showLabels,
      showUnselectedLabels: config.showLabels,
      elevation: config.elevation,
      items: items.map((item) {
        final isCart = item.link == 'cart';
        Widget withCartBadge(Widget child) {
          if (!isCart || cartCount <= 0) return child;
          return Badge(label: Text('$cartCount'), child: child);
        }
        return BottomNavigationBarItem(
          icon: withCartBadge(DesignerNavIcons.icon(item.iconFamily, item.iconName, color: navColorFromHex(item.iconColor))),
          activeIcon: withCartBadge(DesignerNavIcons.icon(item.activeIconFamily, item.activeIconName, color: navColorFromHex(item.activeIconColor))),
          label: item.label,
          backgroundColor: navColorFromHex(item.activeBackgroundColor),
        );
      }).toList(),
    );
  }

  Widget account() => AccountPanel(ordersAppBar: _buildConfiguredAppBar('orders'), onLogin: (token) { woo.setAccountToken(token); setState(() => customerToken = token); unawaited(_checkDesignerAdminAccess(force: true)); push.register(customerJwt: token); unawaited(_refreshCart()); unawaited(_loadSelectedDeliveryAddress()); unawaited(_refreshNotificationCount()); }, onLogout: () async { final token = customerToken; if (token != null) { try { await ArkCustomerApi(token).request('customer/logout', method: 'POST'); } catch (_) {} } woo.setAccountToken(null); try { await push.unlinkAccount(); } catch (_) {} final prefs = await SharedPreferences.getInstance(); await prefs.remove(ArkTenantScope.key('customer_session')); if (mounted) setState(() { customerToken = null; notificationCount = 0; }); }, token: customerToken, onRecentViewed: _openRecentlyViewed, ordersFloatingActionButton: _buildDesignerFloatingAction('orders'));
  @override Widget build(BuildContext context) {
    final titles = ['Shopping', 'Categories', 'Wishlist', 'Cart', 'Account'];
    Widget page;
    if (tab == 0) {
      page = catalog();
    } else if (tab == 1) {
      final sections = _publishedPageSections('categories').map((section) => _designerSection(section, pageKey: 'categories')).toList();
      page = ListView(children: [
        ...sections,
        if (sections.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Product categories are available from the store catalog.'))),
      ]);
    } else if (tab == 2) {
      final sections = _publishedPageSections('wishlist').map((section) => _designerSection(section, pageKey: 'wishlist')).toList();
      page = ListView(children: [
        ...sections,
        if (wishlist.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Your wishlist is empty')))
        else Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: GridView.count(shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), crossAxisCount: 2, childAspectRatio: .66, children: wishlist.map(productCard).toList())),
      ]);
    } else if (tab == 3) {
      page = _cartPage();
    } else {
      final sections = _publishedPageSections('account').map((section) => _designerSection(section, pageKey: 'account')).toList();
      page = Column(children: [
        ...sections,
        Expanded(child: account()),
      ]);
    }
    final currentPageKey = tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home') : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account';
    final configuredAppBar = _buildConfiguredAppBar(currentPageKey);
    final hasHomeDesignerSections = designerConfig['pages'] is Map &&
        (designerConfig['pages'] as Map)['home'] is Map &&
        ((designerConfig['pages'] as Map)['home'] as Map)['sections'] is List;
    final useHomeSliverHeader = tab == 0 && hasHomeDesignerSections &&
        configuredAppBar != null;
    final PreferredSizeWidget? activeAppBar = configuredAppBar ??
        (shouldShowDefaultStoreAppBar(tab)
            ? AppBar(
                title: Text(titles[tab]),
                actions: [
                  IconButton(
                    tooltip: 'Notifications',
                    onPressed: _openNotifications,
                    icon: Stack(clipBehavior: Clip.none, children: [
                      const Icon(Icons.notifications_none_rounded),
                      if (notificationCount > 0)
                        Positioned(
                          right: -2,
                          top: -2,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              color: Colors.red,
                              shape: BoxShape.circle,
                              border: Border.fromBorderSide(
                                BorderSide(color: Colors.white, width: 1.5),
                              ),
                            ),
                          ),
                        ),
                    ]),
                  ),
                ],
              )
            : null);
    return PopScope<void>(
      canPop: tab == 0 && !searchFocusNode.hasFocus,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (searchFocusNode.hasFocus) {
          searchFocusNode.unfocus();
          return;
        }
        if (tab != 0) setState(() => tab = 0);
      },
      child: Scaffold(
      appBar: useHomeSliverHeader ? null : activeAppBar,
      body: SafeArea(top: false, child: page),
      floatingActionButton: _buildDesignerFloatingAction(
        tab == 0 ? (searchFocusNode.hasFocus ? 'search' : 'home')
          : tab == 1 ? 'categories' : tab == 2 ? 'wishlist' : tab == 3 ? 'cart' : 'account',
      ),
      bottomNavigationBar: _buildDesignerBottomNavigation()),
    );
  }
}

class AccountPanel extends StatefulWidget {
  const AccountPanel({super.key, required this.onLogin, required this.onLogout, required this.token, required this.onRecentViewed, this.ordersFloatingActionButton, this.ordersAppBar});
  final ValueChanged<String> onLogin;
  final VoidCallback onLogout;
  final VoidCallback onRecentViewed;
  final String? token;
  final Widget? ordersFloatingActionButton;
  final PreferredSizeWidget? ordersAppBar;
  @override State<AccountPanel> createState() => _AccountPanelState();
}

class _AccountPanelState extends State<AccountPanel> with SingleTickerProviderStateMixin {
  final user = TextEditingController();
  final pass = TextEditingController();
  bool busy = false, profileLoading = false;
  String? error;
  String displayName = 'Customer';
  String email = '';
  late final AnimationController _helloPulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900))..repeat(reverse: true);

  @override void initState() { super.initState(); if (widget.token != null) loadProfile(); }
  @override void didUpdateWidget(covariant AccountPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.token != widget.token && widget.token != null) loadProfile();
    if (widget.token == null) { displayName = 'Customer'; email = ''; }
  }
  @override void dispose() { user.dispose(); pass.dispose(); _helloPulse.dispose(); super.dispose(); }

  Future<void> loadProfile() async {
    final token = widget.token;
    if (token == null) return;
    setState(() => profileLoading = true);
    try {
      final value = await ArkCustomerApi(token).request('customer/me');
      if (!mounted || widget.token != token) return;
      if (value is Map) {
        final first = (value['first_name'] ?? '').toString().trim();
        final last = (value['last_name'] ?? '').toString().trim();
        final full = [first, last].where((v) => v.isNotEmpty).join(' ');
        final candidate = (value['display_name'] ?? '').toString().trim();
        setState(() {
          displayName = candidate.isNotEmpty ? candidate : (full.isNotEmpty ? full : 'Customer');
          email = (value['email'] ?? '').toString();
          profileLoading = false;
        });
      } else if (mounted) setState(() => profileLoading = false);
    } catch (_) {
      if (mounted) setState(() => profileLoading = false);
    }
  }

  Future<void> submit() async {
    setState(() { busy = true; error = null; });
    try {
      final token = await StoreApi.login(user.text, pass.text);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ArkTenantScope.key('customer_session'), token);
      widget.onLogin(token);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _menuTile(BuildContext context, IconData icon, String title, String subtitle, VoidCallback onTap) {
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(17), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .4))),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        leading: Container(width: 45, height: 45, decoration: BoxDecoration(color: purple.withValues(alpha: .09), borderRadius: BorderRadius.circular(13)), child: Icon(icon, color: purple)),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.arrow_forward_ios_rounded, size: 16),
        onTap: onTap,
      ),
    );
  }

  @override Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
    children: [
      if (widget.token == null) ...[
        const Text('Welcome back', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 7),
        const Text('Sign in to see your orders and shopping activity.'),
        const SizedBox(height: 22),
        TextField(controller: user, decoration: const InputDecoration(labelText: 'Email or username', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline), border: OutlineInputBorder())),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 16),
        FilledButton(onPressed: busy ? null : submit, child: busy ? const CircularProgressIndicator() : const Text('SIGN IN')),
      ] else ...[
        AnimatedBuilder(
          animation: _helloPulse,
          builder: (context, child) => Transform.scale(scale: 0.985 + (_helloPulse.value * .015), child: child),
          child: Container(
            padding: const EdgeInsets.all(19),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF302052), Color(0xFF7356A6), Color(0xFF9B72B7)]),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [BoxShadow(color: purple.withValues(alpha: .20), blurRadius: 20, offset: const Offset(0, 9))],
            ),
            child: Row(children: [
              Container(width: 60, height: 60, decoration: BoxDecoration(color: Colors.white.withValues(alpha: .17), shape: BoxShape.circle, border: Border.all(color: Colors.white54)),
                child: Center(child: Text(displayName.trim().isEmpty ? 'G' : displayName.trim().substring(0, 1).toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 25, fontWeight: FontWeight.w800)))),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Hii,', style: TextStyle(color: Colors.white70, fontSize: 14)),
                Text(displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                if (email.isNotEmpty) Text(email, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                if (profileLoading) const Padding(padding: EdgeInsets.only(top: 4), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
              ])),
              IconButton(
                tooltip: 'Edit profile',
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile'))),
                icon: const Icon(Icons.edit_rounded, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: .16)),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 22),
        const Padding(padding: EdgeInsets.only(left: 3, bottom: 10), child: Text('MY ACCOUNT', style: TextStyle(fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w800, color: purple))),
        _menuTile(context, Icons.receipt_long_rounded, 'My Orders', 'Track, cancel and review your purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'My Orders', floatingActionButton: widget.ordersFloatingActionButton, appBar: widget.ordersAppBar)))),
        _menuTile(context, Icons.download_for_offline_rounded, 'Downloads', 'Your available digital purchases', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Downloads')))),
        _menuTile(context, Icons.location_on_rounded, 'Saved Addresses', 'Manage delivery addresses', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Saved Addresses')))),
        _menuTile(context, Icons.person_rounded, 'Edit Profile', 'Update your name and contact details', () => Navigator.push(context, MaterialPageRoute(builder: (_) => CustomerSectionPage(token: widget.token!, section: 'Edit Profile')))),
        _menuTile(context, Icons.history_rounded, 'Recently Viewed', 'Continue browsing products you opened', widget.onRecentViewed),
        const SizedBox(height: 5),
        OutlinedButton.icon(
          onPressed: widget.onLogout,
          icon: const Icon(Icons.logout_rounded),
          label: const Text('LOG OUT'),
          style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.redAccent), padding: const EdgeInsets.symmetric(vertical: 15)),
        ),
      ],
    ],
  );
}

class RecentlyViewedPage extends StatelessWidget {
  const RecentlyViewedPage({super.key, required this.products, required this.onOpen});
  final List<Map<String, dynamic>> products;
  final ValueChanged<Map<String, dynamic>> onOpen;
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Recently Viewed')),
    body: products.isEmpty
      ? const Center(child: Text('Products you view will appear here.'))
      : GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, childAspectRatio: .68, crossAxisSpacing: 11, mainAxisSpacing: 11),
          itemCount: products.length,
          itemBuilder: (context, index) {
            final item = products[index];
            final images = item['images'] is List ? item['images'] as List : const [];
            final image = images.isNotEmpty && images.first is Map ? (images.first['src'] ?? images.first['thumbnail'] ?? '').toString() : '';
            final prices = item['prices'] is Map ? item['prices'] as Map : const {};
            final raw = int.tryParse((prices['price'] ?? '').toString()) ?? 0;
            final digits = (prices['currency_minor_unit'] as num?)?.toInt() ?? 2;
            final amount = prices.isEmpty ? '' : '${prices['currency_symbol'] ?? '₹'}${(raw / (digits == 0 ? 1 : (digits == 1 ? 10 : 100))).toStringAsFixed(digits)}';
            return Card(clipBehavior: Clip.antiAlias, child: InkWell(
              onTap: () => onOpen(item),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: SizedBox(width: double.infinity, child: image.isEmpty ? const Icon(Icons.shopping_bag_outlined, size: 42) : Image.network(image, fit: BoxFit.contain, cacheWidth: (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio / 2).round().clamp(200, 1200), gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 2), child: Text((item['name'] ?? 'Product').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                Padding(padding: const EdgeInsets.fromLTRB(10, 2, 10, 10), child: Text(amount, style: const TextStyle(color: purple, fontWeight: FontWeight.w800))),
              ]),
            ));
          },
        ),
  );
}

