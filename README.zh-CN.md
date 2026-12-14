# gaokun3/build

[English](README.md) · **简体中文**

为华为 MateBook E Go（Gaokun3 / SC8280XP）构建 ARM64 Linux 桌面镜像。支持 Ubuntu 26.04.1、Debian 14（forky）、Fedora 45 和 Arch Linux ARM，每个发行版都可选 GNOME 或 KDE Plasma。镜像使用 GPT、systemd-boot、统一内核镜像（UKI）和 dracut。

内核源码由 [gaokun3/linux](https://github.com/gaokun3/linux) 维护。[gaokun3/firmware](https://github.com/gaokun3/firmware/blob/main/README.zh-CN.md) 维护固件快照，已发布清单保留原来源提交。[gaokun3/packages](https://github.com/gaokun3/packages/blob/main/README.zh-CN.md) 提供内核、固件、板级支持、传感器配置与定制用户态软件包。

## 构建环境

使用 ARM64 Linux 主机或虚拟机。在 Ubuntu / Debian 上安装构建依赖。

```bash
sudo apt-get update
sudo apt-get install -y curl git rsync parted dosfstools e2fsprogs zstd \
  debootstrap debian-archive-keyring python3
```

构建 Fedora 根文件系统还需要 Docker 或 Podman。Arch 经 HTTPS 获取上游最新版 ARM64 引导归档，信任该镜像站。此归档没有单独固定哈希或验证分离签名。发行版软件包仍按正常策略验证签名。

## 本地构建

以下命令生成 Ubuntu GNOME 镜像。

```bash
sudo ./build.sh rootfs ubuntu gnome
sudo ./build.sh image ubuntu gnome
```

每次指定一个发行版（`ubuntu`、`debian`、`fedora`、`arch`）和一个桌面（`gnome`、`kde`），两个阶段使用同一组合。`WORKDIR` 默认为 `./out`，Fedora 可设置 `CONTAINER_RUNTIME` 选择 Docker 或 Podman。

1. `rootfs` 校验公钥哈希，配置[签名软件源](https://github.com/gaokun3/repo/blob/main/README.zh-CN.md)，用 APT、DNF5 或 Pacman 安装清单中的软件包，暂缓生成 UKI。
2. `image` 把根文件系统复制到新磁盘镜像，配置首次启动、目标 EFI 分区与内核参数，调用已安装的 UKI 钩子。检查内核、传感器数据、软件包清单和 UKI。整个过程不改动宿主机磁盘分区和 EFI NVRAM。

## 修改预装软件

构建脚本依次合并下列文件，重复包名保留第一次出现的位置。每行写一个原生包名，支持空行与 `#` 注释。

| 文件 | 适用范围 |
| --- | --- |
| `packages/<distro>/common.txt` | 该发行版的两个桌面。内核跟踪包和 `gaokun3-userspace` 写在 `# Gaokun3 packages` 下，空一行后再列 `fprintd` 等发行版软件。 |
| `packages/<distro>/<desktop>.txt` | 特定桌面的软件，如 Plasma 的网络管理工具 |

[packages](packages) 下各发行版独立维护清单。要给全部镜像添加软件，请修改四份 `common.txt`。内核跟踪包（Ubuntu、Debian、Arch 用 `linux-gaokun3`，Fedora 用 `kernel-gaokun3`）会带入运行时、固件和板级支持，头文件按需安装。Fedora 还显式指定 `pd-mapper` 以安装映射服务。[用户态元包](https://github.com/gaokun3/packages/blob/main/userspace.json) 会带入对应的驱动、库和 `gaokun3-sensors-config`。硬件依赖变化时修改元包配方。常规软件包更新只需部署新版签名源。要让新镜像包含更新，从 `rootfs` 重新构建即可。

组装新镜像时，`image` 从 `/usr/share/gaokun3/boot.env` 读取 DTB 路径和板级启动参数。`gaokun3-support` 从 1.0.0-4 起提供此文件。如果旧构建目录中缺少该文件，请先运行 `sudo ./build.sh rootfs <发行版> <桌面>` 重建根文件系统，再运行 `image`。构建器补充根分区 UUID 和 `rw`，Fedora 还会追加 `lsm=` 参数。已安装系统通过 `/etc/kernel/cmdline` 自定义启动参数。按需安装可选包 `gaokun3-el2` 后会新增并存的 `[EL2/KVM]` UKI 启动项，并在生成 EL2 UKI 时仅剥离 `arm64.nopauth` 以启用硬件 PAC，同时原样保留默认 EL1 启动项。按需安装可选包 `gaokun3-visor` 后可切换到支持触控与 Logo 过渡的 Visor 图形引导器，同时保留 `systemd-boot` 以便卸载时自动还原。

[build.env](build.env) 管理发行版引导源、分区大小、软件源地址、公钥指纹与哈希。镜像专用策略放在 `board/`。Ubuntu 和 Debian 共用基础索引，各自只启用匹配的用户态索引。Fedora 校验仓库元数据和包签名。Arch 使用临时构建密钥环，首次启动在设备上独立初始化。首次启动不联网升级。用户在设备上创建账户，镜像不预设密码或 SSH 主机密钥。

## GitHub Actions 与验收

[Build Gaokun3 Image](https://github.com/gaokun3/build/actions/workflows/build-image.yml) 默认选择 Ubuntu GNOME，关闭 `publish_release`。发行版或桌面可以单独选 `all`，两项都选 `all` 生成八个镜像。main 匹配路径的推送自动构建八个镜像，单独改文档不会触发。

每个任务校验 SHA256 并测试压缩流。每份制品包括 `*.img.zst`、`*.sha256`、`*.manifest.txt` 和 `*.packages.txt`。清单记录构建提交、内核、软件源和包列表哈希。发行版与项目软件源均会更新，实际安装版本以包列表为准。下载后用 `zstd -dk` 解压并保留压缩文件，再用 `sha256sum -c` 检查校验文件。本地产物位于 `out/artifacts/`。

已安装的系统请参考[软件源使用说明](https://github.com/gaokun3/repo/blob/main/README.zh-CN.md)。升级前挂载 `/boot/efi`，保留可启动的旧内核、模块和 UKI。发布前在真机上验证启动、回退、休眠恢复、网络、音频、USB-C、相机、触控、笔、指纹、传感器和 VA-API。手动发布会重新构建并逐项上传，使用新标签避免覆盖，完整发布需核对 32 个文件。
