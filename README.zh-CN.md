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

发行版可选 `ubuntu`、`debian`、`fedora`、`arch`，桌面可选 `gnome`、`kde`。本地命令每次接受一个具体组合。

| 阶段 | 工作内容 |
| --- | --- |
| `platform` | 可选预取，例如 `./build.sh platform ubuntu`。获取内核、固件和板级支持包。内核由 packages 单独构建。 |
| `rootfs` | 安装发行版软件包，以及指定版本的 Gaokun3 用户态包与传感器配置。 |
| `image` | 创建 GPT 镜像并安装平台运行时包，默认不装头文件。写入内核参数、fstab 和镜像专用配置，再调用已安装的 UKI 钩子。仅操作新镜像，保留宿主机磁盘和 EFI NVRAM。 |

`image` 会自动获取 `build.env` 固定的三个公开 Release 中需要的运行时包。构建器校验每份清单的 SHA256，再按清单校验软件包。无需 GitHub 登录、Actions 令牌或运行编号。本地验证时可通过 `PLATFORM_PACKAGES_DIR` 指向可信的已解压制品。

## GitHub Actions

[镜像工作流](https://github.com/gaokun3/build/actions/workflows/build-image.yml) 与本地共用 `build.sh`。手动运行默认选择 Ubuntu 和 GNOME，发布开关默认关闭。

| distro | desktop | 镜像数量 |
| --- | --- | --- |
| 单个发行版 | 单个桌面 | 1 |
| 单个发行版 | `all` | 2 |
| `all` | 单个桌面 | 4 |
| `all` | `all` | 8 |

在 `main` 上修改工作流指定的构建输入或脚本会构建全部八张镜像。仅更新 README 不会触发构建。上传前会核对校验值、测试压缩流，并在日志中打印清单和校验值。

手动开启 `publish_release` 将重新构建，各任务完成后分别上传到 Release。请使用新标签，避免替换同名文件。发布完整矩阵时，应核对八组文件，每组包含镜像、校验值和清单。

## 配置

- `build.env` 固定内核与固件来源、平台包标签及清单哈希、用户态包哈希、更新源及公钥、发行版来源和分区大小。
- `packages/<distro>/<desktop>.txt` 是可编辑的软件包列表。
- `board/` 存放首次启动、SDDM、Fedora SELinux 及软件源配置。
- `WORKDIR` 指定构建目录，默认 `./out`。
- `PLATFORM_PACKAGES_DIR` 指定用于本地验证的平台包目录。
- `CONTAINER_RUNTIME` 可为 Fedora 指定 Docker 或 Podman。

镜像不预设用户密码、免密 sudo 或桌面偏好。SSH 主机密钥由发行版在首次启动时生成。KDE 初次创建账户时，如果设置密码被中断，可继续完成设置。

## 输出与更新

镜像、清单与 SHA256 文件位于 `out/artifacts/`。内核、模块、DTB、固件和板级配置均由原生包管理。

当前构建脚本在安装固定版本的平台包后启用 [Gaokun3 签名软件源](https://github.com/gaokun3/repo/blob/main/README.zh-CN.md)。首次启动不会自动联网升级。

- Ubuntu 和 Debian 为该源指定单独的 APT 公钥。
- Fedora 同时验证仓库元数据签名与 RPM 包签名。
- Arch 首次启动时通过 `gaokun3-pacman-init.service` 为每台设备单独初始化 Pacman 密钥环。

仓库内的公钥由 `build.env` 固定 SHA256。轮换密钥时，对照软件源文档核实完整指纹。用户态包和传感器配置仍单独发布。

升级前挂载 `/boot/efi`，保留本机 `cmdline`、`entry-token` 以及一套已知可启动的旧内核与配套模块。软件包钩子生成 UKI 并保留 systemd-boot 的启动选择策略。旧镜像若采用手动复制的文件，需要先验证迁移方案，避免覆盖发行版管理的文件。

只更新内核时，可用 apt、dnf 或 pacman 安装匹配的包，也可从对应 Release 下载该发行版的运行时包，按 `SHA256SUMS` 核对后一起安装。头文件按需安装。依赖满足时可保留现有固件及板级支持包，二者也可独立更新。

CI 检查软件包和镜像组装。发布前还需真机验证启动、待机恢复、音频（包括两个 USB-C 口）、Wi-Fi、蓝牙、摄像头、手写笔、传感器、指纹和 VA-API。
