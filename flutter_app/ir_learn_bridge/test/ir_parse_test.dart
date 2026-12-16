import 'package:flutter_test/flutter_test.dart';
import '../lib/main.dart';

void main() {
  test('parseIrFile reads official format', () {
    const content = '''
Filetype: IR signals file
Version: 1
# 
name: Power
type: parsed
protocol: RCA
address: 0F 00 00 00
command: 54 00 00 00
# 
name: Raw1
type: raw
frequency: 36000
duty_cycle: 0.25
data: 9000 4500 560 560
# 
''';
    final m = Project.parseIrFile(content);
    expect(m.length, 2);
    expect(m['Power']!.proto, 'RCA');
    expect(m['Power']!.addr, 0x0F);
    expect(m['Power']!.cmd, 0x54);
    expect(m['Raw1']!.freq, 36000);
    expect(m['Raw1']!.duty, 0.25);
    expect(m['Raw1']!.timings, [9000, 4500, 560, 560]);
  });
}
