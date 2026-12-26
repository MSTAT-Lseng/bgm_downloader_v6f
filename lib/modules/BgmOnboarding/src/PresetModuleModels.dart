// BgmOnboarding
// Remote catalog and the installed-version snapshot supplied by the app.

enum PresetModuleChannel {
  stable('稳定版'),
  beta('测试版');

  const PresetModuleChannel(this.displayTitle);
  final String displayTitle;
}

class PresetModuleItem {
  final String name;
  final String package;
  final String versionName;
  final int versionCode;
  final String? compatible;
  final String description;
  final String? icon;
  final String download;

  const PresetModuleItem({
    required this.name,
    required this.package,
    required this.versionName,
    required this.versionCode,
    this.compatible,
    required this.description,
    this.icon,
    required this.download,
  });

  factory PresetModuleItem.fromJson(Object? json) {
    if (json
        case {
          'name': String name,
          'package': String package,
          'versionName': String versionName,
          'versionCode': int versionCode,
          'description': String description,
          'download': String download,
        }
        when json['compatible'] is String? && json['icon'] is String?) {
      return PresetModuleItem(
        name: name,
        package: package,
        versionName: versionName,
        versionCode: versionCode,
        description: description,
        download: download,
        compatible: json['compatible'] as String?,
        icon: json['icon'] as String?,
      );
    }
    throw const FormatException('模块信息格式有误。');
  }

  Uri? get resolvedDownloadURL => _resolve(download);

  Uri? get resolvedIconURL {
    final url = _resolve(icon);
    return url?.scheme == 'http' ? url!.replace(scheme: 'https') : url;
  }

  Uri? _resolve(String? template) {
    if (template == null) return null;
    final url = Uri.tryParse(
      template
          .trim()
          .replaceAll(r'${versionName}', versionName)
          .replaceAll(r'${versionCode}', versionCode.toString())
          .replaceAll(r'${package}', package),
    );
    if (url == null ||
        url.host.isEmpty ||
        (url.scheme != 'https' && url.scheme != 'http')) {
      return null;
    }
    return url;
  }

  PresetModuleInstallState installState(InstalledPresetModuleInfo? installed) {
    if (installed == null) return PresetModuleInstallState.notInstalled;
    return installed.versionCode >= versionCode
        ? PresetModuleInstallState.upToDate
        : PresetModuleInstallState.updateAvailable;
  }
}

class PresetModuleCatalog {
  final List<PresetModuleItem> stable;
  final List<PresetModuleItem> beta;

  const PresetModuleCatalog({this.stable = const [], this.beta = const []});

  factory PresetModuleCatalog.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('推荐模块列表格式有误。');
    }
    List<PresetModuleItem> read(PresetModuleChannel channel) {
      final items = json[channel.name];
      if (items == null) return const [];
      if (items is! List) {
        throw FormatException('${channel.displayTitle}列表格式有误。');
      }
      return items.map(PresetModuleItem.fromJson).toList(growable: false);
    }

    return PresetModuleCatalog(
      stable: read(PresetModuleChannel.stable),
      beta: read(PresetModuleChannel.beta),
    );
  }

  List<PresetModuleItem> get allModules => [...stable, ...beta];
  bool get isEmpty => stable.isEmpty && beta.isEmpty;
}

class InstalledPresetModuleInfo {
  final String package;
  final String versionName;
  final int versionCode;

  const InstalledPresetModuleInfo({
    required this.package,
    required this.versionName,
    required this.versionCode,
  });
}

typedef InstalledPresetModulesProvider =
    Future<Map<String, InstalledPresetModuleInfo>> Function();
typedef PresetModuleInstaller = Future<void> Function(PresetModuleItem item);

enum PresetModuleInstallState {
  notInstalled,
  updateAvailable,
  upToDate;

  bool get isSelectable => this != upToDate;
}

class PresetModuleError implements Exception {
  final String message;

  const PresetModuleError.invalidResponse() : message = '收到无效的网络响应。';
  PresetModuleError.httpStatus(int code) : message = '服务器返回异常状态码（HTTP $code）。';
  PresetModuleError.decodingFailed(String detail)
    : message = '解析推荐模块列表失败：$detail';
  PresetModuleError.networkFailure(String detail) : message = '网络请求失败：$detail';
  PresetModuleError.invalidDownloadURL(String url) : message = '模块下载地址无效：$url';

  @override
  String toString() => message;
}
