import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import 'screen_wake.dart';

/// Empêche la veille sous Linux, par toutes les voies que les bureaux
/// connaissent.
///
/// Retour du 30 décembre : sous Ubuntu, la machine se mettait en veille
/// pendant une vidéo, faute de geste au clavier ou à la souris. OMNIA ne le
/// demandait qu'au portail du bureau (`org.freedesktop.portal.Inhibit`, par
/// wakelock_plus), et rien du tout pendant un son. Il le demande désormais à
/// la fois :
/// - au gestionnaire de session de GNOME (`org.gnome.SessionManager`), la
///   voie de Totem et de Firefox sous Ubuntu ;
/// - à l'interface d'économiseur d'écran (`org.freedesktop.ScreenSaver`), celle
///   de KDE, de XFCE et des autres ;
/// - au portail du bureau.
///
/// Chaque voie est essayée à part : une voie absente ne retient pas les
/// autres, et aucune ne peut interrompre la lecture.
class LinuxScreenWake implements ScreenWake {
  LinuxScreenWake({DBusClient? client, this.appName = 'OMNIA'}) : _given = client;

  final DBusClient? _given;
  DBusClient? _opened;

  /// La connexion au bus de session, ouverte à la première demande : une
  /// session sans D-Bus (tests, serveur) ne doit rien coûter, ni échouer.
  DBusClient get _client => _given ?? (_opened ??= DBusClient.session());

  /// Nom donné au système, celui qu'il affiche parmi les « applications qui
  /// empêchent la mise en veille ».
  final String appName;

  WakeNeed _need = WakeNeed.none;

  /// Les demandes en cours, à retirer quand la lecture n'en a plus besoin.
  final List<Future<void> Function()> _releases = [];

  /// Les changements sont faits l'un après l'autre : une demande en retard
  /// ne doit pas en écraser une plus récente.
  Future<void> _queue = Future<void>.value();

  // Drapeaux d'inhibition de GNOME et du portail.
  static const int _suspend = 4;
  static const int _idle = 8;

  @override
  Future<void> setKeepAwake(bool keepAwake) => setNeed(keepAwake ? WakeNeed.display : WakeNeed.none);

  @override
  Future<void> setNeed(WakeNeed need) {
    _queue = _queue.then((_) => _apply(need)).catchError((Object e) {
      debugPrint('OMNIA : veille ($e)');
    });
    return _queue;
  }

  Future<void> _apply(WakeNeed need) async {
    if (need == _need) return;
    _need = need;
    await _releaseAll();
    switch (need) {
      case WakeNeed.none:
        return;
      case WakeNeed.system:
        await _gnome(_suspend, 'Lecture d’un son');
        await _portal(_suspend, 'Lecture d’un son');
      case WakeNeed.display:
        await _gnome(_suspend | _idle, 'Lecture d’une vidéo');
        await _screenSaver('Lecture d’une vidéo');
        await _portal(_suspend | _idle, 'Lecture d’une vidéo');
    }
  }

  Future<void> _releaseAll() async {
    final releases = List.of(_releases);
    _releases.clear();
    for (final release in releases) {
      try {
        await release();
      } on Object {
        // Déjà retirée : la session ou le service a pu redémarrer.
      }
    }
  }

  /// GNOME : `Inhibit(app_id, toplevel_xid, reason, flags)` rend un cookie.
  Future<void> _gnome(int flags, String reason) async {
    try {
      final manager = DBusRemoteObject(
        _client,
        name: 'org.gnome.SessionManager',
        path: DBusObjectPath('/org/gnome/SessionManager'),
      );
      final reply = await manager.callMethod(
        'org.gnome.SessionManager',
        'Inhibit',
        [DBusString(appName), const DBusUint32(0), DBusString(reason), DBusUint32(flags)],
        replySignature: DBusSignature('u'),
      );
      final cookie = reply.returnValues.single.asUint32();
      _releases.add(
        () => manager.callMethod(
          'org.gnome.SessionManager',
          'Uninhibit',
          [DBusUint32(cookie)],
          replySignature: DBusSignature.empty,
        ),
      );
    } on Object {
      // Pas de GNOME sur ce bureau : les autres voies suffisent.
    }
  }

  /// KDE, XFCE et les autres : `Inhibit(application, reason)` rend un cookie.
  Future<void> _screenSaver(String reason) async {
    for (final path in const ['/org/freedesktop/ScreenSaver', '/ScreenSaver']) {
      try {
        final saver = DBusRemoteObject(
          _client,
          name: 'org.freedesktop.ScreenSaver',
          path: DBusObjectPath(path),
        );
        final reply = await saver.callMethod(
          'org.freedesktop.ScreenSaver',
          'Inhibit',
          [DBusString(appName), DBusString(reason)],
          replySignature: DBusSignature('u'),
        );
        final cookie = reply.returnValues.single.asUint32();
        _releases.add(
          () => saver.callMethod(
            'org.freedesktop.ScreenSaver',
            'UnInhibit',
            [DBusUint32(cookie)],
            replySignature: DBusSignature.empty,
          ),
        );
        return;
      } on Object {
        // Chemin absent sur ce bureau : on essaie l'autre.
      }
    }
  }

  /// Le portail du bureau : `Inhibit(window, flags, options)` rend une
  /// demande, qu'on referme pour lever l'inhibition.
  Future<void> _portal(int flags, String reason) async {
    try {
      final portal = DBusRemoteObject(
        _client,
        name: 'org.freedesktop.portal.Desktop',
        path: DBusObjectPath('/org/freedesktop/portal/desktop'),
      );
      final reply = await portal.callMethod(
        'org.freedesktop.portal.Inhibit',
        'Inhibit',
        [
          const DBusString(''),
          DBusUint32(flags),
          DBusDict.stringVariant({'reason': DBusString(reason)}),
        ],
        replySignature: DBusSignature('o'),
      );
      final handle = reply.returnValues.single.asObjectPath();
      _releases.add(
        () => DBusRemoteObject(_client, name: 'org.freedesktop.portal.Desktop', path: handle)
            .callMethod('org.freedesktop.portal.Request', 'Close', [], replySignature: DBusSignature.empty),
      );
    } on Object {
      // Pas de portail : les autres voies suffisent.
    }
  }
}
