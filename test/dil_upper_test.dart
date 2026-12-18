import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/l10n/dil.dart';

void main() {
  test('upper writes Turkish capitals in Turkish', () {
    expect(upper('Dinliyor', turkish: true), 'DİNLİYOR');
    expect(upper('Kapalı ışık', turkish: true), 'KAPALI IŞIK');
    expect(upper('çğöşü', turkish: true), 'ÇĞÖŞÜ');
    expect(upper('Listening', turkish: false), 'LISTENING');
  });

  test('upper follows the language in use', () {
    Dil.set('tr');
    expect(upper('bağlanıyor'), 'BAĞLANIYOR');
    Dil.set('en');
    expect(upper('idle'), 'IDLE');
    Dil.set('sistem');
  });

  test('only a Turkish locale is Turkish; Catalan, Czech, Welsh are not', () {
    expect(Dil.localeOf('tr_TR'), 'tr');
    expect(Dil.localeOf('ca_ES'), 'en');
    expect(Dil.localeOf('cs_CZ'), 'en');
    expect(Dil.localeOf('cy_GB'), 'en');
    expect(Dil.localeOf('en_US'), 'en');
    // The bare C locale says nothing: Yankı's own language.
    expect(Dil.localeOf('C'), 'tr');
    expect(Dil.localeOf('C.UTF-8'), 'tr');
    expect(Dil.localeOf(''), 'tr');
    expect(Dil.systemOf({'LANG': 'cs_CZ.UTF-8'}), 'en');
    expect(Dil.systemOf({'LANG': 'C.UTF-8'}), 'tr');
  });
}
