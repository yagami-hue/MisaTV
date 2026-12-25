enum WindowsDecoder {
  automatic('自动'),
  d3d11('D3D11 优先'),
  mft('MFT 优先'),
  dxva('DXVA 优先'),
  software('软件解码');

  const WindowsDecoder(this.label);
  final String label;

  List<String>? get order {
    if (this == automatic) return null;
    if (this == software) return const ['FFmpeg', 'dav1d'];
    final first = switch (this) {
      d3d11 => 'D3D11',
      dxva => 'DXVA',
      _ => 'MFT:d3d=11',
    };
    return [
      first,
      for (final name in const [
        'MFT:d3d=11',
        'D3D11',
        'DXVA',
        'CUDA',
        'hap',
        'FFmpeg',
        'dav1d',
      ])
        if (name != first) name,
    ];
  }
}

/// Linux 内置 MDK 播放器的解码器选择。
/// `automatic` 使用 fvp 默认顺序（x86_64 为 VAAPI → CUDA → VDPAU → FFmpeg）。
enum LinuxDecoder {
  automatic('自动（硬解优先）'),
  vaapi('VAAPI 优先'),
  vdpau('VDPAU 优先'),
  cuda('CUDA / NVDEC 优先'),
  rkmpp('Rockchip / rkmpp 优先'),
  v4l2m2m('V4L2M2M 优先（树莓派）'),
  software('软件解码');

  const LinuxDecoder(this.label);
  final String label;

  List<String>? get order {
    if (this == automatic) return null;
    if (this == software) return const ['FFmpeg', 'dav1d'];
    if (this == rkmpp) return const ['rockchip', 'rkmpp', 'FFmpeg', 'dav1d'];
    if (this == v4l2m2m) {
      return const ['V4L2M2M', 'FFmpeg:hwcontext=drm', 'FFmpeg', 'dav1d'];
    }
    final first = switch (this) {
      vaapi => 'VAAPI',
      vdpau => 'VDPAU',
      _ => 'CUDA',
    };
    return [
      first,
      for (final name in const [
        'VAAPI',
        'CUDA',
        'VDPAU',
        'hap',
        'FFmpeg',
        'dav1d',
      ])
        if (name != first) name,
    ];
  }
}

enum TextureLimit {
  original('原始尺寸', 0),
  window('匹配开播窗口', -1),
  fullHd('最高 1080p', 1080),
  hd('最高 720p', 720);

  const TextureLimit(this.label, this.height);
  final String label;
  final int height;

  // FVP 的 maxWidth/maxHeight 会把小视频放大。在创建纹理前单独限幅，
  // 保持原媒体尺寸、截图和播放布局语义，不在拖动窗口时重建播放器。
  (int, int) constrain(
    int w,
    int h, {
    int windowWidth = 0,
    int windowHeight = 0,
  }) {
    if (this == original || w <= 0 || h <= 0) return (w, h);
    final maxW = this == window ? windowWidth : height * 16 ~/ 9;
    final maxH = this == window ? windowHeight : height;
    if (maxW <= 0 || maxH <= 0 || (w <= maxW && h <= maxH)) return (w, h);
    if (w * maxH > h * maxW) {
      return (maxW, (h * maxW / w).round().clamp(1, maxH));
    }
    return ((w * maxH / h).round().clamp(1, maxW), maxH);
  }
}

class WindowsRender {
  const WindowsRender({
    this.decoder = WindowsDecoder.automatic,
    this.linuxDecoder = LinuxDecoder.automatic,
    this.limit = TextureLimit.original,
    this.reuse = false,
    this.statistics = true,
  });
  final WindowsDecoder decoder;
  final LinuxDecoder linuxDecoder;
  final TextureLimit limit;
  final bool reuse;
  final bool statistics;

  WindowsRender copyWith({
    WindowsDecoder? decoder,
    LinuxDecoder? linuxDecoder,
    TextureLimit? limit,
    bool? reuse,
    bool? statistics,
  }) => WindowsRender(
    decoder: decoder ?? this.decoder,
    linuxDecoder: linuxDecoder ?? this.linuxDecoder,
    limit: limit ?? this.limit,
    reuse: reuse ?? this.reuse,
    statistics: statistics ?? this.statistics,
  );

  factory WindowsRender.fromJson(Object? raw) {
    if (raw is! Map) return const WindowsRender();
    return WindowsRender(
      decoder: WindowsDecoder.values.firstWhere(
        (v) => v.name == raw['decoder'],
        orElse: () => WindowsDecoder.automatic,
      ),
      linuxDecoder: LinuxDecoder.values.firstWhere(
        (v) => v.name == raw['linuxDecoder'],
        orElse: () => LinuxDecoder.automatic,
      ),
      limit: TextureLimit.values.firstWhere(
        (v) => v.name == raw['limit'],
        orElse: () => TextureLimit.original,
      ),
      reuse: raw['reuse'] == true,
      statistics: raw['statistics'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
    'decoder': decoder.name,
    'linuxDecoder': linuxDecoder.name,
    'limit': limit.name,
    'reuse': reuse,
    'statistics': statistics,
  };
}
