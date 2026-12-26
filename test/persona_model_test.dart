import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snow_fish/models/base_entity.dart';
import 'package:snow_fish/models/persona.dart';
import 'package:snow_fish/pages/admin_persona_page.dart';
import 'package:snow_fish/services/share_service.dart';
import 'package:snow_fish/theme/app_theme.dart';

void main() {
  test('分享文案始终是标题 + 短链两行', () {
    final post = BaseEntity(
      id: '29a9c55a-f4db-4a7c-ab0d-d6901062e657',
      userId: 'u1',
      entityType: 'post',
      title: '此乃何物？',
      createdAt: DateTime(2026),
    );
    expect(ShareService.postUrl(post.id), 'https://skneo.club/29a9c55a');
    expect(
      ShareService.postText(post),
      '此乃何物？\nhttps://skneo.club/29a9c55a',
    );
  });

  test('Persona 从 personas 行解析，缺省字段有兜底', () {
    final persona = Persona.fromJson({
      'user_id': 'p1',
      'nickname': '崇礼单板阿澈',
      'bio': '雪龄三年',
      'avatar_url': 'https://media.skneo.club/a.jpg',
      'contact_phone': '13800138000',
    });
    expect(persona.userId, 'p1');
    expect(persona.nickname, '崇礼单板阿澈');
    expect(persona.isActive, isTrue);
    expect(persona.kind, 'persona');
    expect(persona.contactPhone, '13800138000');
  });

  test('PersonaActivityRequest 解析报名列表行', () {
    final request = PersonaActivityRequest.fromJson({
      'request_id': 'r1',
      'entity_id': 'e1',
      'entity_title': '明天崇礼约滑',
      'applicant_id': 'u1',
      'applicant_nickname': '雪友A',
      'created_at': '2026-12-26T15:34:02+00:00',
    });
    expect(request.requestId, 'r1');
    expect(request.applicantNickname, '雪友A');
    expect(request.createdAt, isNotNull);
  });

  testWidgets('新建水军页面能打开，空昵称点保存会提示', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const AdminPersonaEditPage()),
    );
    expect(find.text('新建水军'), findsOneWidget);
    await tester.ensureVisible(find.text('保存'));
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(find.text('请填写昵称'), findsOneWidget);
  });
}
