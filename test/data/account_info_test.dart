import 'package:flutter_test/flutter_test.dart';
import 'package:bukanero/data/account_info.dart';

void main() {
  test('lê a validade do user_info', () {
    final AccountInfo? a = parseAccountInfo(<String, dynamic>{
      'user_info': <String, dynamic>{
        'max_connections': '2',
        'exp_date': '1893456000',
      },
    });
    expect(a?.expiresAt, DateTime.fromMillisecondsSinceEpoch(1893456000000));
  });

  test('sem user_info ou sem validade: nulo', () {
    expect(parseAccountInfo(<String, dynamic>{}), isNull);
    expect(parseAccountInfo('x'), isNull);
    expect(
      parseAccountInfo(<String, dynamic>{
        'user_info': <String, dynamic>{'status': 'Active'},
      }),
      isNull,
    );
    expect(
      parseAccountInfo(<String, dynamic>{
        'user_info': <String, dynamic>{'exp_date': '0'},
      }),
      isNull,
    );
  });
}
