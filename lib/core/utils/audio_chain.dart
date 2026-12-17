import '../models/equalizer.dart';

/// Étiquette de la chaîne audio quand elle amplifie : c'est par elle qu'on
/// règle le gain sans refaire la chaîne.
const String boostChainLabel = 'omnia';

/// Plafond du limiteur : −1 dB sous le maximum numérique (0,891), la marge
/// d'usage contre les crêtes qui naissent entre deux échantillons.
const double limiterCeiling = 0.891;

/// Le filtre d'amplification, réglable en marche (`af-command`).
String boostFilter(double gain) => 'volume=volume=${gain.toStringAsFixed(4)}:precision=float';

/// Chaîne de filtres audio de mpv (`af`).
///
/// Jusqu'à 100 % : l'égaliseur seul, ou rien — le son ne passe par aucun
/// traitement. Au-delà, l'amplification [boost] (en amplitude), puis un
/// limiteur. mpv applique son propre volume après tous les filtres : amplifier
/// avec lui laissait les crêtes dépasser le maximum numérique, où elles
/// étaient coupées net — le grésillement entendu dès 130 %. Ici le limiteur
/// vient après l'amplification et rabaisse ces crêtes en douceur, avec 5 ms
/// d'avance : le son devient fort, sans jamais saturer.
String audioFilterChain({required List<double> equalizerGains, required double boost}) {
  final parts = [...Equalizer.bandFiltersFor(equalizerGains)];
  final amplified = boost > 1;
  if (amplified) {
    parts
      ..add(boostFilter(boost))
      ..add('alimiter=limit=$limiterCeiling:attack=5:release=80:asc=1:level=0');
  }
  if (parts.isEmpty) return '';
  final graph = 'lavfi=[${parts.join(',')}]';
  return amplified ? '@$boostChainLabel:$graph' : graph;
}
