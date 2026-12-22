import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/constants/geo.dart';
import 'package:snow_fish/constants/geo_hot.dart';
import 'package:snow_fish/theme/app_theme.dart';
import 'package:snow_fish/widgets/app/app_field.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await GeoRepository.instance.load();
  });

  test('地区列表按热度排序：热门省份/区县/雪场排在前面', () {
    final geo = GeoRepository.instance;
    // 省份：河北、北京、吉林…排前面，而不是 geo.json 里的原始顺序（北京在第一位）。
    expect(geo.provinceNames.first, '河北');
    expect(geo.provinceNames[1], '北京');

    // 区县：崇礼是第一个；北京下属的区县里密云排第一。
    expect(geo.districtPaths.first.path, '河北·张家口·崇礼');
    final beijing = geo.provinces.firstWhere((p) => p.name == '北京');
    final beijingDistricts = beijing.city('北京')!.districtNames;
    expect(beijingDistricts.first, '密云');
    expect(beijingDistricts.indexOf('延庆'), 1);

    // 雪场：崇礼里万龙排第一，蜜云里南山排第一。
    final chongli = geo.provinces
        .firstWhere((p) => p.name == '河北')
        .city('张家口')!
        .district('崇礼')!;
    expect(chongli.resorts.first, '万龙');
    final miyun = beijing.city('北京')!.district('密云')!;
    expect(miyun.resorts.first, '南山');

    // 全部雪场（除占位）第一个也是热门雪场。
    final resorts = geo.allResorts.where((r) => r != geo.noFixedResort);
    expect(resorts.first, hotResorts.first);
  });

  test('名单里的每个热门条目都真实存在（防止写错名字导致排序失效）', () {
    final geo = GeoRepository.instance;
    final provinceNames = geo.provinceNames.toSet();
    for (final name in hotProvinces) {
      expect(provinceNames.contains(name), isTrue, reason: '省份不存在: $name');
    }
    final cityKeys = <String>{};
    final districtKeys = <String>{};
    for (final province in geo.provinces) {
      for (final city in province.cities) {
        cityKeys.add('${province.name}·${city.name}');
        for (final district in city.districts) {
          districtKeys.add('${province.name}·${city.name}·${district.name}');
        }
      }
    }
    for (final key in hotCities) {
      expect(cityKeys.contains(key), isTrue, reason: '城市不存在: $key');
    }
    for (final key in hotDistricts) {
      expect(districtKeys.contains(key), isTrue, reason: '区县不存在: $key');
    }
    final allResorts = geo.allResorts.toSet();
    for (final name in hotResorts) {
      expect(allResorts.contains(name), isTrue, reason: '雪场不存在: $name');
    }
  });

  testWidgets('点选字段的标签与提示文字不重叠', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AppPickerField(
              label: '活动雪场',
              value: '',
              hint: '选择雪场',
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    final labelRect = tester.getRect(find.text('活动雪场'));
    final hintRect = tester.getRect(find.text('选择雪场'));
    // 标签浮在边框上方，提示在框内，两者必须上下分开，不能叠在一起。
    expect(labelRect.bottom <= hintRect.top + 0.5, isTrue);
  });
}
