import 'package:dio/dio.dart';
import 'package:doudou/utils/update_checker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockDio extends Mock implements Dio {}

Response<dynamic> releasesResponse(Object data, {int statusCode = 200}) {
  return Response<dynamic>(
    requestOptions: RequestOptions(),
    data: data,
    statusCode: statusCode,
  );
}

void main() {
  late MockDio dio;

  setUp(() {
    dio = MockDio();
  });

  test('returns the highest stable GitLab release newer than the app',
      () async {
    when(() => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        )).thenAnswer((_) async => releasesResponse([
          {'tag_name': 'nightly'},
          {'tag_name': 'v24.0.1'},
          {'tag_name': 'v24.1.0'},
          {'tag_name': 'v24.2.0-beta.1'},
          {'tag_name': 'not-a-version'},
        ]));

    final latest = await newVersionCheck('24.0.0', dio: dio);

    expect(latest, '24.1.0');
  });

  test('returns null when the installed version is current', () async {
    when(() => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        )).thenAnswer((_) async => releasesResponse([
          {'tag_name': 'v24.0.0'},
        ]));

    expect(await newVersionCheck('24.0.0+7', dio: dio), isNull);
  });

  test('paginates GitLab release responses', () async {
    final pages = <int>[];
    when(() => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        )).thenAnswer((invocation) async {
      final query = invocation.namedArguments[#queryParameters] as Map;
      final page = query['page'] as int;
      pages.add(page);
      if (page == 1) {
        return releasesResponse(
          List.generate(100, (_) => {'tag_name': 'v24.0.0'}),
        );
      }
      return releasesResponse([
        {'tag_name': 'v24.3.0'},
      ]);
    });

    final latest = await newVersionCheck('24.0.0', dio: dio);

    expect(latest, '24.3.0');
    expect(pages, [1, 2]);
  });

  test('returns null for failed or malformed responses', () async {
    when(() => dio.get<dynamic>(
              any(),
              queryParameters: any(named: 'queryParameters'),
            ))
        .thenAnswer(
            (_) async => releasesResponse({'error': 'no'}, statusCode: 500));

    expect(await newVersionCheck('24.0.0', dio: dio), isNull);

    when(() => dio.get<dynamic>(
          any(),
          queryParameters: any(named: 'queryParameters'),
        )).thenThrow(DioException(requestOptions: RequestOptions()));

    expect(await newVersionCheck('24.0.0', dio: dio), isNull);
  });

  test('project links use the GitLab repository and never openlyst.ink', () {
    expect(doudouGitLabUrl, 'https://gitlab.com/Openlyst/doudou');
    expect(doudouReleasesUrl, 'https://gitlab.com/Openlyst/doudou/-/releases');
    expect(
      doudouReleaseUrl('24.1.0'),
      'https://gitlab.com/Openlyst/doudou/-/releases/v24.1.0',
    );
    expect(doudouReleasesUrl.contains('openlyst.ink'), isFalse);
  });
}
