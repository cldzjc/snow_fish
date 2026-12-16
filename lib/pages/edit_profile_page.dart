import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../utils/custom_cropper.dart';
import '../services/profile_media_uploader.dart';
import '../services/profile_sync_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../widgets/app/app_avatar.dart';
import '../widgets/app/app_button.dart';
import '../widgets/app/app_field.dart';
import '../widgets/app/geo_picker_sheet.dart';

/// EditProfilePage
/// - Fetches current user's row in `user_profiles`
/// - Allows editing username, intro
/// - Pick avatar / cover / video files using FilePicker
/// - For each picked file: call Supabase Edge Function `get-oss-upload-url` to get `uploadUrl` + `publicUrl`, then HTTP PUT file bytes to `uploadUrl`
/// - On success, updates `user_profiles` with returned `publicUrl`s
class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key});

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  final _usernameController = TextEditingController();
  final _introController = TextEditingController();
  String? _residentRegion;
  String _residentResort = '暂无固定雪场';

  String? _avatarUrl;
  String? _coverUrl;

  PlatformFile? _pickedAvatar;
  PlatformFile? _pickedCover;

  bool _isSaving = false;
  bool _isCroppingCover = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;

    final res = await Supabase.instance.client
        .from('user_profiles')
        .select()
        .eq('id', user.id)
        .maybeSingle();

    if (res != null) {
      final data = res as Map<String, dynamic>?;
      if (data != null) {
        setState(() {
          // Support both old/new column names: username <-> nickname, intro <-> bio,
          // cover_url <-> background_url, video_url <-> profile_video_url
          _usernameController.text =
              (data['username'] as String?) ??
              (data['nickname'] as String?) ??
              '';
          _introController.text =
              (data['intro'] as String?) ?? (data['bio'] as String?) ?? '';
          _avatarUrl =
              (data['avatar_url'] as String?) ?? (data['avatar'] as String?);
          _coverUrl =
              (data['cover_url'] as String?) ??
              (data['background_url'] as String?);
          _residentRegion = (data['resident_region'] as String?)?.trim();
          _residentResort =
              (data['resident_resort'] as String?)?.trim().isNotEmpty == true
              ? data['resident_resort'] as String
              : '暂无固定雪场';
        });
      }
    }
  }

  Future<void> _pickAvatar() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (result != null && result.files.isNotEmpty) {
      setState(() => _pickedAvatar = result.files.first);
    }
  }

  Future<void> _pickCover() async {
    if (_isCroppingCover) return;
    _isCroppingCover = true;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        withData: true,
      );
      if (result != null && result.files.isNotEmpty) {
        final pickedFile = result.files.first;
        final source = await _readBytes(pickedFile);
        if (source == null || !mounted) return;

        // 裁剪背景图为 16:9 比例
        final croppedBytes = await cropImageWithUi(
          context,
          source,
          aspectRatio: AppSize.profileCoverAspect,
          title: '裁剪背景图',
        );

        if (croppedBytes != null && mounted) {
          setState(
            () => _pickedCover = PlatformFile(
              name: pickedFile.name,
              size: croppedBytes.length,
              bytes: croppedBytes,
            ),
          );
        }
      }
    } finally {
      _isCroppingCover = false;
    }
  }

  /// Web 下没有可读路径，只能用内存里的字节；移动端才回退到读文件。
  Future<Uint8List?> _readBytes(PlatformFile file) async {
    if (file.bytes != null) return file.bytes;
    final path = file.path;
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// 保存：文字字段直接写库，头像 / 背景图丢到后台上传。
  ///
  /// 用户点完「保存」立刻退出页面，不再盯着「等待头像上传…上传完毕…」的进度；
  /// 传完并过审后会弹一条「上传完毕」。
  Future<void> _save() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先登录')));
      return;
    }

    setState(() => _isSaving = true);
    try {
      final updates = <String, dynamic>{
        'nickname': _usernameController.text.trim(),
        'bio': _introController.text.trim(),
        if (_residentRegion != null && _residentRegion!.isNotEmpty)
          'resident_region': _residentRegion,
        'resident_resort': _residentResort,
      };

      final existingRow = await Supabase.instance.client
          .from('user_profiles')
          .select('id')
          .eq('id', user.id)
          .maybeSingle();

      if (existingRow == null) {
        await Supabase.instance.client
            .from('user_profiles')
            .insert({'id': user.id, ...updates});
      } else {
        await Supabase.instance.client
            .from('user_profiles')
            .update(updates)
            .eq('id', user.id);
      }

      final nickname = updates['nickname'] as String?;
      if (nickname != null && nickname.trim().isNotEmpty) {
        await ProfileSyncService().updateNickname(nickname);
      }

      final avatar = _pickedAvatar;
      final cover = _pickedCover;

      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop(true);

      if (avatar == null && cover == null) {
        messenger.showSnackBar(const SnackBar(content: Text('保存完毕')));
        return;
      }
      // 图片在后台传；完成 / 失败由 ProfileMediaUploader 自己弹提示。
      unawaited(
        ProfileMediaUploader.upload(
          userId: user.id,
          avatar: avatar,
          cover: cover,
        ),
      );
    } catch (e) {
      debugPrint('EditProfilePage._save error: $e');
      final errStr = e.toString();
      String userMessage = '保存失败: $errStr';
      if (errStr.contains('认证失败') ||
          errStr.contains('JWT') ||
          errStr.contains('401')) {
        userMessage = '登录已过期，请退出后重新登录';
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userMessage), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('编辑资料')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppField(
              label: '昵称',
              requiredMark: true,
              child: AppTextField(
                controller: _usernameController,
                hint: '你的雪友昵称',
              ),
            ),
            const SizedBox(height: AppSpace.lg),

            AppField(
              label: '个性签名',
              child: AppTextField(
                controller: _introController,
                hint: '一句话介绍',
                minLines: 3,
                maxLines: 4,
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            AppField(
              label: '常驻地区',
              child: RegionField(
                region: _residentRegion ?? '',
                resort: _residentResort,
                onChanged: (selection) => setState(() {
                  _residentRegion = selection.region;
                  _residentResort = selection.resort;
                }),
              ),
            ),
            const SizedBox(height: AppSpace.lg),

            AppField(
              label: '头像',
              child: Row(
                children: [
                  _pickedAvatar != null
                      ? ClipOval(
                          child: SizedBox(
                            width: 72,
                            height: 72,
                            child: _pickedAvatar!.bytes != null
                                ? Image.memory(
                                    _pickedAvatar!.bytes!,
                                    fit: BoxFit.cover,
                                  )
                                : Image.file(
                                    File(_pickedAvatar!.path!),
                                    fit: BoxFit.cover,
                                  ),
                          ),
                        )
                      : AppAvatar(url: _avatarUrl, size: 72),
                  const SizedBox(width: AppSpace.lg),
                  AppButton(
                    label: '选择头像',
                    variant: AppButtonVariant.outline,
                    dense: true,
                    onPressed: _pickAvatar,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.lg),

            AppField(
              label: '背景图',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: SizedBox(
                      height: 104,
                      width: double.infinity,
                      child: _pickedCover != null
                          ? (_pickedCover!.bytes != null
                                ? Image.memory(
                                    _pickedCover!.bytes!,
                                    fit: BoxFit.cover,
                                  )
                                : Image.file(
                                    File(_pickedCover!.path!),
                                    fit: BoxFit.cover,
                                  ))
                          : (_coverUrl != null && _coverUrl!.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: _coverUrl!,
                                    fit: BoxFit.cover,
                                    placeholder: (context, url) =>
                                        Container(color: context.colors.soft),
                                    errorWidget: (context, url, error) =>
                                        Container(color: context.colors.soft),
                                  )
                                : Container(color: context.colors.soft)),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  AppButton(
                    label: '选择背景图',
                    variant: AppButtonVariant.outline,
                    dense: true,
                    onPressed: _pickCover,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.xxl),

            AppButton(
              label: '保存',
              expand: true,
              loading: _isSaving,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}
