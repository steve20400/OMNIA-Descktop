import 'package:flutter_test/flutter_test.dart';
import 'package:omnia/core/models/equalizer.dart';
import 'package:omnia/core/utils/audio_chain.dart';
import 'package:omnia/core/utils/volume_curve.dart';

void main() {
  group('La loi de VLC', () {
    test('100 % rend le son tel quel, 200 % le multiplie par 8 (+18 dB)', () {
      expect(vlcGain(100), 1);
      expect(vlcGain(150), closeTo(3.375, 1e-9));
      expect(vlcGain(200), 8);
      expect(vlcGain(50), closeTo(0.125, 1e-9));
    });

    test('le bureau n’amplifie qu’au-delà de 100 %', () {
      expect(boostGainFor(0), 1);
      expect(boostGainFor(80), 1);
      expect(boostGainFor(100), 1);
      expect(boostGainFor(130), closeTo(2.197, 1e-9));
      expect(boostGainFor(200), 8);
      expect(boostGainFor(250), 8, reason: 'Borné à 200 %.');
    });
  });

  group('La chaîne audio du bureau', () {
    test('jusqu’à 100 %, rien de plus que l’égaliseur', () {
      expect(audioFilterChain(equalizerGains: Equalizer.flat, boost: 1), isEmpty);
      final bass = Equalizer.presets['bass']!;
      expect(
        audioFilterChain(equalizerGains: bass, boost: 1),
        Equalizer.filterFor(bass),
        reason: 'Sans amplification, la chaîne est celle d’avant : aucun limiteur.',
      );
    });

    test('au-delà, l’amplification puis le limiteur, dans cet ordre', () {
      final chain = audioFilterChain(equalizerGains: Equalizer.flat, boost: 8);
      expect(chain, startsWith('@$boostChainLabel:lavfi=['));
      final boost = chain.indexOf('volume=volume=8.0000:precision=float');
      final limiter = chain.indexOf('alimiter=limit=$limiterCeiling');
      expect(boost, isNonNegative);
      expect(limiter, greaterThan(boost),
          reason: 'Un limiteur placé avant l’amplification ne protégerait de rien.');
      expect(chain, contains('level=0'),
          reason: 'Sans cela, le limiteur remonterait lui-même le niveau.');
    });

    test('l’égaliseur reste devant l’amplification', () {
      final chain = audioFilterChain(equalizerGains: Equalizer.presets['rock']!, boost: 2);
      expect(chain.indexOf('equalizer='), lessThan(chain.indexOf('volume=volume=')));
      expect(chain, contains('alimiter='));
    });

    test('le limiteur garde une marge sous le maximum numérique', () {
      expect(limiterCeiling, lessThan(1));
      expect(limiterCeiling, greaterThan(0.8));
    });
  });
}
