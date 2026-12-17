import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_preferences.dart';
import '../core/models/window_sizes.dart';
import '../core/providers.dart';
import '../core/utils/platform_session.dart';
import '../l10n/app_localizations.dart';
import 'app_close.dart';
import 'screens/player_screen.dart';
import 'screens/splash_screen.dart';
import 'theme/omnia_theme.dart';
import 'widgets/audio_extraction_banner.dart';
import 'widgets/connect_transfer_widgets.dart';

/// Clé globale pour accéder au navigateur racine depuis n'importe où
/// (notamment lors des demandes de fermeture du système).
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Racine de l'application : thème, localisation, écran unique.
///
/// Mémorise aussi la géométrie de fenêtre et met à jour le titre natif.
class OmniaApp extends ConsumerStatefulWidget {
  const OmniaApp({super.key, this.onExit, this.showSplash = false});

  /// Appelé quand le système demande la fermeture de l'application : libère
  /// ce qui doit l'être (verrou d'instance unique) avant de quitter.
  final Future<void> Function()? onExit;

  /// Active l'animation de chargement initiale (Splash Screen) lors du démarrage à froid.
  final bool showSplash;

  @override
  ConsumerState<OmniaApp> createState() => _OmniaAppState();
}

class _OmniaAppState extends ConsumerState<OmniaApp> {
  StreamSubscription<void>? _geometrySub;
  StreamSubscription<void>? _closeSub;
  StreamSubscription<void>? _transferSub;
  Timer? _saveDebounce;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    final window = ref.read(windowServiceProvider);
    window.setMinimumSize(WindowSizes.mainMinimum);
    _geometrySub = window.geometryChanges.listen((_) {
      _saveDebounce?.cancel();
      _saveDebounce = Timer(const Duration(milliseconds: 400), _saveGeometry);
    });
    _closeSub = window.closeRequests.listen((_) {
      closeApplication(ref);
    });
    // Un fichier proposé par l'appareil relié : la demande s'affiche où
    // qu'on soit dans OMNIA, et rien ne s'écrit sans réponse.
    _transferSub = listenForIncomingTransfers(ref, rootNavigatorKey);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        final canClose = await handleUnsavedChangesGuard(ref);
        if (!canClose) {
          return AppExitResponse.cancel; // Interrompt la fermeture système !
        }

        // La même séquence bornée que la fermeture par la croix : le son, puis
        // l'état, chacun avec son délai maximal. Ici c'est le système qui
        // ferme la fenêtre, OMNIA n'a donc pas à la détruire lui-même — et
        // surtout il n'attend plus l'arrêt de libmpv, qui retenait la fenêtre
        // jusqu'à ce que Windows la déclare « ne répond pas ».
        await runExitSequence(exitStepsFor(ref, closeWindow: () async {}));
        await widget.onExit?.call();
        return AppExitResponse.exit;
      },
    );
  }

  Future<void> _saveGeometry() async {
    // Le mini-lecteur n'est pas la fenêtre principale : l'enregistrer comme
    // telle ferait rouvrir OMNIA en vignette. La géométrie principale,
    // agrandissement compris, reste celle d'avant (le mini-lecteur la rend à
    // sa sortie) ; lui retient à part sa place et sa taille.
    if (ref.read(playbackStateProvider).miniPlayer) {
      await _saveMiniGeometry();
      return;
    }

    final window = ref.read(windowServiceProvider);
    final settings = ref.read(settingsStoreProvider);
    final maximized = await window.isMaximized();
    await settings.setWindowMaximized(maximized);
    if (maximized || await window.isFullscreen()) return;

    final bounds = await window.getBounds();
    // Sous Wayland, la position rapportée est toujours (0, 0) : l'enregistrer
    // ferait revenir la fenêtre dans le coin à chaque démarrage. On ne garde
    // alors que la taille, et le compositeur choisit la place.
    await settings.setWindowBounds(
      isWaylandSession
          ? Rect.fromLTWH(0, 0, bounds.width, bounds.height)
          : bounds,
    );
  }

  /// Place (coin haut-gauche) et grand côté du mini-lecteur, repris à sa
  /// prochaine ouverture.
  Future<void> _saveMiniGeometry() async {
    final window = ref.read(windowServiceProvider);
    final settings = ref.read(settingsStoreProvider);
    final bounds = await window.getBounds();
    // Un mini-lecteur agrandi par le système (Win+↑, double clic) n'a rien à
    // retenir : place et taille seraient celles de l'écran, reprises à
    // l'entrée suivante.
    final maximized = await window.isMaximized();
    // Relu après l'attente : pendant la sortie du mini-lecteur, la fenêtre a
    // déjà repris sa taille.
    if (!mounted || maximized) return;
    final state = ref.read(playbackStateProvider);
    if (!state.miniPlayer) return;
    // Sous Wayland, la position rapportée est toujours (0, 0).
    if (!isWaylandSession) await settings.setMiniPosition(bounds.topLeft);
    // Le grand côté ne vaut que pour l'image (le bandeau audio a une taille
    // fixe), et seulement si la fenêtre en a bien la forme.
    final aspect = state.videoAspect;
    if (aspect != null &&
        bounds.height > 0 &&
        (bounds.width / bounds.height / aspect - 1).abs() < 0.02) {
      await settings.setMiniLongSide(bounds.longestSide);
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _closeSub?.cancel();
    _transferSub?.cancel();
    _saveDebounce?.cancel();
    _geometrySub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // La liaison OMNIA Connect vit ici, à la racine : les commandes reçues et
    // l'état envoyé ne dépendent plus de la fenêtre OMNIA Connect, qu'on ferme
    // précisément pour regarder.
    ref.watch(connectLinkProvider);

    // Titre natif de la fenêtre : « fichier — OMNIA ».
    ref.listen(playbackStateProvider.select((s) => s.file?.name), (_, name) {
      final title = name == null ? 'OMNIA' : '$name — OMNIA';
      ref.read(windowServiceProvider).setTitle(title);
    });

    final themeMode = ref.watch(preferencesProvider.select((p) => p.themeMode));
    final language = ref.watch(preferencesProvider.select((p) => p.language));

    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: 'OMNIA',
      debugShowCheckedModeBanner: false,
      // L'extraction du son se suit de partout : son bandeau est posé
      // au-dessus des écrans, et non dans l'un d'eux.
      builder: (context, child) => Stack(
        children: [
          ?child,
          const AudioExtractionBanner(),
        ],
      ),
      theme: buildOmniaTheme(Brightness.light),
      darkTheme: buildOmniaTheme(Brightness.dark),
      // Le sombre est le thème d'OMNIA ; clair et système se choisissent
      // dans les paramètres.
      themeMode: switch (themeMode) {
        AppThemeMode.dark => ThemeMode.dark,
        // Mixte : l'interface est claire ; la scène se met en sombre
        // d'elle-même (MediaStageTheme).
        AppThemeMode.light || AppThemeMode.mixed => ThemeMode.light,
        AppThemeMode.system => ThemeMode.system,
      },
      // Langue imposée par les paramètres, sinon celle du système.
      locale: switch (language) {
        AppLanguage.system => null,
        AppLanguage.fr => const Locale('fr'),
        AppLanguage.en => const Locale('en'),
      },
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // Français par défaut si la langue du système n'est pas prise en charge.
      localeResolutionCallback: (locale, supported) {
        if (locale == null) return const Locale('fr');
        for (final s in supported) {
          if (s.languageCode == locale.languageCode) return s;
        }
        return const Locale('fr');
      },
      home: widget.showSplash
          ? const SplashScreen(targetWidget: PlayerScreen())
          : const PlayerScreen(),
    );
  }
}
