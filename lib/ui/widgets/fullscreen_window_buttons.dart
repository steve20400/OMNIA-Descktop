import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/commands/player_command.dart';
import '../../core/providers.dart';
import '../../l10n/app_localizations.dart';
import '../app_close.dart';
import '../theme/omnia_theme.dart';
import 'omnia_icon_button.dart';

/// Les boutons de la fenêtre en plein écran : en sortir, ou fermer OMNIA.
///
/// En plein écran, la barre de titre disparaît, et avec elle le bouton de
/// fermeture : il fallait repasser en fenêtre ou en mini-lecteur pour
/// pouvoir fermer l'application (retour du 22 décembre). Ces deux boutons la
/// remplacent, en haut à droite, et suivent les contrôles : visibles au
/// moindre mouvement, effacés pendant le film.
class FullscreenWindowButtons extends ConsumerWidget {
  const FullscreenWindowButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.overlay,
        borderRadius: OmniaMetrics.controlRadius,
        border: Border.all(color: colors.seam),
      ),
      child: Padding(
        padding: const EdgeInsets.all(OmniaMetrics.space1),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OmniaIconButton(
              icon: Icons.fullscreen_exit_rounded,
              tooltip: l10n.exitFullscreen,
              onPressed: () => ref.dispatch(const ExitFullscreen()),
            ),
            OmniaIconButton(
              icon: Icons.close_rounded,
              tooltip: l10n.closeWindow,
              // Même chemin que le bouton de la barre de titre : un document
              // modifié demande d'abord s'il faut l'enregistrer.
              onPressed: () => closeApplication(ref, context),
            ),
          ],
        ),
      ),
    );
  }
}
