{ pkgs, ... }:

# Blender 5.2.0 (官网预编译包) —— 与 blender.nix 的 5.3.0 并存。
#
# 为什么两个版本并存:
#   有些插件在 5.3 上跑不起来 (例如依赖旧 API 的), 需要退回 5.2 用。
#   两个模块各自是独立派生的, 不冲突; 注意:
#   - 它们分别读各自的 ~/.config/blender/5.2 和 ~/.config/blender/5.3, 插件互相独立
#   - 命令名不同: 5.3 是 blender, 5.2 是 blender520
#   - 桌面入口用独立文件名 (blender.desktop 与 blender52.desktop) 和独立图标,
#     启动器里两个都会出现
#
# 为什么不用 nixpkgs 里的 blender:
# 1. nixpkgs 的 blender 是源码编译的, 改版本号会触发本地编译(几小时), 没法锁版本。
# 2. 更关键: nixpkgs 构建把 OpenImageIO 的 Python 绑定剔掉了, 而 MACHIN3tools
#    之类的插件顶层就 import OpenImageIO, 会导致插件装不上。官方包自带绑定。
#
# 升级版本: 改下面 version 和 hash 两行, hash 这样拿:
#   nix store prefetch-file --json \
#     https://download.blender.org/release/Blender<主.次>/blender-<版本>-linux-x64.tar.xz \
#     | jq -r .hash
# 可用版本列表: https://download.blender.org/release/
#
# 插件不归 Nix 管: 本模块只装 Blender 本体, 插件由 Blender 自己管理 ——
#   偏好设置 > 扩展 > 右上角下拉 > Install from Disk, 选 zip 即可
#   (装进 ~/.config/blender/5.2/extensions/user_default/, 不需要 rebuild)。
# 极少数老式插件需要放进 ~/.config/blender/5.2/scripts/addons/ 才能加载
#   (例如 MACHIN3tools: 它有 `from . import bl_info`, 被当作 extension 加载会失败)。
let
  inherit (pkgs)
    lib
    fetchurl
    stdenv
    stdenvNoCC
    makeWrapper
    patchelf
    addDriverRunpath
    file
    libx11
    libxrender
    libxfixes
    libxi
    libxext
    libxxf86vm
    libxcursor
    libxinerama
    libxrandr
    libxdamage
    libxcomposite
    libsm
    libice
    libGL
    vulkan-loader
    libxkbcommon
    alsa-lib
    pipewire
    pulseaudio
    ;

  version = "5.2.0";

  # 包文件的 SHA-256 (SRI 格式)。换版本必须更新, 获取方法:
  #   nix store prefetch-file --json \
  #     https://download.blender.org/release/Blender<主.次>/blender-<版本>-linux-x64.tar.xz \
  #     | jq -r .hash
  # 例如 5.2.0:
  #   nix store prefetch-file --json \
  #     https://download.blender.org/release/Blender5.2/blender-5.2.0-linux-x64.tar.xz | jq -r .hash
  hash = "sha256-lvbBgaMPSVBgeDnchNQqNUslDYoCMbCYtZt7xpw1HEg=";

  dynamicLinker = stdenv.cc.bintools.dynamicLinker;

  # 官方包是给通用 Linux 编译的, 依赖的 X11/GL/vulkan 库得手动指过去
  glibc = lib.makeLibraryPath [
    libx11
    libxrender
    libxfixes
    libxi
    libxext
    libxxf86vm
    libxcursor
    libxinerama
    libxrandr
    libxdamage
    libxcomposite
    libsm
    libice
    libGL
    vulkan-loader
    libxkbcommon
    stdenv.cc.cc
    alsa-lib
    pipewire
    pulseaudio
  ];

  blender = stdenvNoCC.mkDerivation {
    pname = "blender";
    inherit version;

    # 官网目录按 <主.次> 分 (Blender5.2/), 不是主版本号 (Blender5/), 所以用 majorMinor
    src = fetchurl {
      url = "https://download.blender.org/release/Blender${lib.versions.majorMinor version}/blender-${version}-linux-x64.tar.xz";
      inherit hash;
    };

    sourceRoot = "blender-${version}-linux-x64";
    nativeBuildInputs = [ makeWrapper patchelf addDriverRunpath file ];
    dontBuild = true;

    # 官方包里不止 blender 一个可执行文件: 还有 <版本>/python/bin/python3.x 等。
    # Blender 安装扩展时会去调用它, 解释器不对就会报
    #   "Could not start dynamically linked executable: .../python3.13"
    # 所以把所有 ELF 可执行文件都 patch 一遍, 不能只处理 $out/blender。
    # stdenv 在 install 之后、wrap 之前自动跑 preFixup hook, 此时 $out 已完整。
    preFixup = ''
      patchElf() {
        while read -r f; do
          if file -b "$f" | grep -q '^ELF'; then
            patchelf --set-interpreter ${dynamicLinker} "$f" 2>/dev/null || true
          fi
        done
      }
      find $out -type f -perm -u+x | patchElf
    '';

    installPhase = ''
      runHook preInstall

      # 目录结构必须原样保留: blender 靠 /proc/self/exe 找同级的 lib/ 和 <版本>/ 目录
      mkdir -p $out/bin
      cp -a ./. $out/
      rm -f $out/blender-launcher $out/blender-thumbnailer $out/blender-softwaregl

      # 图标和 .desktop 都用独立名字, 避免和 blender.nix (5.3.0) 的
      # blender.svg / blender.desktop 同名而互相覆盖。
      install -Dm644 $out/blender.svg $out/share/icons/hicolor/scalable/apps/blender52.svg
      mkdir -p $out/share/applications
      # .desktop 不能用缩进的 heredoc: 行首空白会被当成内容, 解析会失败。
      sed 's/^ *//' > $out/share/applications/blender52.desktop <<'DESKTOP_EOF'
      [Desktop Entry]
      Type=Application
      Name=Blender 5.2
      GenericName=3D modeler
      Comment=Blender 5.2.0 (官网预编译包)
      Exec=blender520 %f
      Icon=blender52
      Terminal=false
      Categories=Graphics;3DGraphics;
      MimeType=application/x-blender;
      DESKTOP_EOF
      rm -f $out/blender.desktop $out/blender.svg $out/blender-symbolic.svg

      # 官方包的 ELF 解释器指向 /lib64/ld-linux-x86-64.so.2, NixOS 上不存在。
      # 逐个 patch 见上面的 preFixup (含 5.2/python/bin/python3.x)。

      # 命令名必须是 blender520, 而且不能再在 bin/ 下生成 blender ——
      # 两个包同时装进 environment.systemPackages 时, bin/blender 会按某种顺序
      # 互相覆盖, 导致 blender 这个命令实际指向 5.2.0。
      # $out/blender (真实二进制) 必须保留: blender 靠 /proc/self/exe 找同级的 lib/ 和 5.2/ 目录。
      makeWrapper $out/blender $out/bin/blender520 \
        --prefix LD_LIBRARY_PATH : ${glibc}

      runHook postInstall
    '';

    meta = {
      description = "3D Creation/Animation/Publishing System 5.2.0 (官网预编译包)";
      homepage = "https://www.blender.org";
      license = lib.licenses.gpl2Plus;
      platforms = [ "x86_64-linux" ];
      mainProgram = "blender520";
    };
  };
in
{
  environment.systemPackages = [ blender ];
}
