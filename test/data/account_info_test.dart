import 'package:flutter_test/flutter_test.dart';
import 'package:bukanero/data/account_info.dart';

void main() {
  test('lê telas e validade do user_info', () {
    final AccountInfo? a = parseAccountInfo(<String, dynamic>{
      'user_info': <String, dynamic>{
        'max_connections': '2',
        'active_cons': '1',
        'exp_date': '1893456000',
      },
    });
    expect(a?.maxConnections, 2);
    expect(a?.activeConnections, 1);
    expect(a?.freeConnections, 1);
    expect(a?.expiresAt, DateTime.fromMillisecondsSinceEpoch(1893456000000));
  });

  test('sem user_info ou sem dados úteis: nulo', () {
    expect(parseAccountInfo(<String, dynamic>{}), isNull);
    expect(parseAccountInfo('x'), isNull);
    expect(
      parseAccountInfo(<String, dynamic>{
        'user_info': <String, dynamic>{'status': 'Active'},
      }),
      isNull,
    );
  });

  test('validade zero ou ausente fica sem data', () {
    final AccountInfo? a = parseAccountInfo(<String, dynamic>{
      'user_info': <String, dynamic>{'max_connections': 1, 'exp_date': null},
    });
    expect(a?.maxConnections, 1);
    expect(a?.expiresAt, isNull);
    expect(a?.freeConnections, isNull);
  });
}
