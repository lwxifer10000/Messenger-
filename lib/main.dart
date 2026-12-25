import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_shell.dart';
import 'core/app_instances.dart' as api;
import 'core/call_audio_engine.dart';
import 'translations.dart';
import 'mesh/native_mesh_bridge.dart';
import 'navigation_stack.dart';
import 'data/backup_metadata.dart';
import 'services/deep_link_handler.dart';
import 'services/app_lock.dart';
import 'services/inbox_startup.dart';
import 'data/attachment_file_cache.dart';
import 'services/local_notifications.dart';
import 'services/notification_open_intent.dart';
import 'data/theme_language_prefs.dart';
import 'services/people_refresh_scheduler.dart';
import 'services/incoming_share_check.dart';
import 'ui/theme.dart';
import 'services/app_updater.dart';
import 'ui/ui_request_state.dart';
import 'data/github_api_cache.dart';
import 'util/js_compat.dart' as js;

Future<void> main() => _launch(service: false);

// Called only by the authenticated Android inbox service. No Flutter view
// or first frame is required for restoring the existing relay subscriptions.
@pragma('vm:entry-point')
Future<void> inboxMain() => _launch(service: true);

Future<void> _launch({required bool service}) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Render the permission gate without serializing disk cleanup and the
  // audio library load. Wait for both before allowing any new media writes.
  final warmup = Future.wait<Object?>([
    wipeMediaCache(coldStart: true),
    prepareAudio(),
  ]);
  final prefs = await Prefs.load();
  final theme = await ThemeController.load(prefs);
  theme.attach();
  await initLocale(prefs);
  mesh = MeshBridge();

  final state = api.state;
  final router = RipploRouter();
  final lock = AppLock(
    mesh: mesh,
    state: state,
    saveSettings: api.saveSettings,
  );
  final notifications = Notifications(
    allowChat: (id) {
      final chat = api.core.chatOf(id);
      return chat != null &&
          !chat.vaultHidden &&
          !chat.excluded &&
          chat['alerts'] != 'off';
    },
    mesh: mesh,
    visible: () =>
        Notifications.foreground() &&
        !lock.locked &&
        !state.lockedCall &&
        state.call == null &&
        !ui.hasSheet,
    hidePreview: () =>
        state.settings.privateAlerts ||
        state.settings.appLock ||
        lock.locked ||
        state.lockedCall,
  );
  api.notifySink = notifications.notifier;
  api.core.buzzNotifier = notifications.buzz;
  router.addListener(() => notifications.setOpenChat(router.chatId));

  final updater = Updater(
    mesh: mesh,
    state: state,
    ui: ui,
    native: mesh.isNative,
    getJson: createGithub(
      fetchFn: httpGhFetch,
      storage: PrefsGhStorage(await SharedPreferences.getInstance()),
    ),
    openUrl: (u) =>
        js.fire(launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication)),
  );
  final scheduler = Scheduler(state: state, refreshPeople: api.refreshPeople);
  final openIntent = OpenIntent(
    mesh: mesh,
    state: state,
    acceptCall: api.acceptCall,
    openChat: router.chat,
    openRadio: () => router.push('/radio'),
    notifications: notifications,
  );
  final links = DeepLinks(
    state: state,
    ui: ui,
    add: (url) => api.addContactFromLink(url, 'link'),
    openContact: router.contact,
  );

  final inbox = service && await authorizeInbox(mesh);
  if (service && !inbox) await waitForInboxWindow();

  Future<void> start() async {
    await warmup;
    await api.init();
    lock.start(
      background: inbox
          ? WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed
          : WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.detached,
    );
    if (inbox) await waitForInboxWindow();
    js.fire(updater.start());
    scheduler.start();
    startBackup(mesh, state, await updater.version());
    startShare(mesh, ui);
    openIntent.start();
    links.start();
  }

  Future<void> restart() async {
    await lock.restoreProfile(() async {
      ui.reset();
      router.push('/');
      await api.core.close();
      await wipeMediaCache();
      await api.init();
    });
    // Do not open a system picker over an old or locked profile.
    if (!lock.locked && state.ready) {
      try {
        await mesh.backupChooseFolder();
      } catch (_) {}
    }
  }

  runApp(
    RipploApp(
      theme: theme,
      state: state,
      lock: lock,
      router: router,
      updater: updater,
      granted: inbox,
      onGranted: start,
      onRestored: () => js.fire(restart()),
    ),
  );
  if (inbox) await start();
}
