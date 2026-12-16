<p align="center"><img src="docs/AppIcon.png" width="160" alt="iMacLink 图标"></p>

# iMacLink

> 🧟 弗兰肯斯坦式组合：**MacBook 是大脑**，**iMac 是身体**。

把一台旧 iMac（5K 或其他型号）用作新款 Mac 的**有线外接显示器**，思路与 RetinaRelay、Luna Display 这类应用相同。iMac 的键盘和鼠标也能控制 Mac：合上 MacBook，iMac 就成了一台完整的工作站。

作者：Lucas Aymard · 版本 0.5.1 · 原型，不提供任何担保 · 界面支持 18 种语言，默认英语。

🇬🇧 [English](README.md) · 🇫🇷 [Français](README.fr.md) · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 [Español](README.es.md) · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 **简体中文**

## 功能

- **扩展或镜像显示**：在 Mac 上创建一块虚拟显示器“iMac 5K”（2560×1440 @2x），在 iMac 上全屏显示。位置（左、右、上、下）和显示器名称均可自定义。
- **自适应画质**：BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps，根据连接的承载能力自动选择，也可以手动固定。只发送发生变化的 64×64 图块。
- **低延迟**：iMac 的 GPU 直接读取 BC7/BC1 数据块，无需解码。指针不属于画面的一部分：其位置以 250 Hz 发送，由 iMac 自己绘制。
- **声音**：在 iMac 的扬声器上播放 Mac 的声音，无需安装驱动（Core Audio 捕获，macOS 14.2 及以上），并同步 Mac 的音量。
- **iMac 键盘和鼠标 → Mac**：指针、点按、触控板或妙控鼠标的平滑滚动、键盘和修饰键。
- **在 Mac 上设置 iMac**：亮度、睡眠、声音、登录时打开、推荐的节能设置……iMac 上无需键盘。
- **能源**，类似 caffeinate 或 Amphetamine：让 Mac 保持唤醒、保持其屏幕常亮、MacBook 合盖模式（见下文）。
- **可靠的重新连接**：睡眠后，Mac 先连接上次已知的地址（约 1 秒），再通过 Bonjour 连接；半断开的连接会在 4 秒内被发现；可以通过以太网唤醒 iMac（网络唤醒）。
- **有线优先**：雷雳网桥或以太网。Wi‑Fi 绝不会被误认为有线连接，默认关闭。
- **18 种语言**：🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦（从右到左）🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼。iMac 跟随 Mac 的语言。
- **诊断**：实时统计、两端日志、一键导出诊断信息。

## 工作原理

```
 Main Mac (Host)                                          iMac (Viewer)
 ───────────────                                          ─────────────
 Virtual display "iMac 5K" 2560×1440 @2x                  Full-screen window
        │ ScreenCaptureKit (BGRA 5120×2880)                      ▲
        ▼                                                        │ Metal: BC7/BC1 read as-is
 Quality rung chosen automatically:                              │ by the GPU, HEVC decoded in hardware
   BC7 60 fps → BC1 60 fps → BC1 30 fps → HEVC 60 fps            │
        │ 64×64 tile diff + LZ4 (BC)                             │
        ▼                                                        │
 TCP over Thunderbolt Bridge / Ethernet ────────────────────────►┘
 Separate control channel: cursor 250 Hz, ping 60 Hz, sound, volume, display sleep,
 iMac settings driven from the Mac, iMac keyboard and mouse → Mac
```

Mac 每秒检查连接是否跟得上（丢帧、往返时间）。吃力时降一档；当上一档能装进实测带宽时再升回去，中间留有间隔，避免来回跳动。保持 30 秒的档位会按连接记住，下次连接时直接使用。

## 安装

1. 从[最新版本](https://github.com/lucasaym/imaclink/releases/latest)下载 **iMacLink-x.y.z.dmg** 并打开。
2. 在主 Mac 上，把 **iMacLink Host** 拖到“应用程序”。在 iMac 上，把 **iMacLink Viewer** 拖到“应用程序”。
3. 用雷雳或以太网线连接两台 Mac，然后打开两个应用。

**首次打开。** 这两个应用尚未经过 Apple 公证，所以 macOS 会各拦截一次：
- macOS 15 Sequoia 或更高版本：打开应用，关闭提示，然后前往 *系统设置 › 隐私与安全性*，点按 **仍要打开**。
- macOS 14 或更早版本（例如 iMac）：按住 Control 键点按应用，选择 *打开*，再点按一次 *打开*。

**Mac 上的权限。** 系统请求时允许 *录屏*，然后重新打开 iMacLink Host。为了播放声音，macOS 还会请求录制系统音频。要用 iMac 的键盘和鼠标控制 Mac，需要允许 *辅助功能*。面板会显示缺少哪些权限，并提供前往相应设置的按钮。

| | 主 Mac（iMacLink Host） | iMac（iMacLink Viewer） |
|---|---|---|
| 硬件 | 搭载 Apple 芯片的 Mac | 搭载 Intel 的 iMac（在 2015 款 5K iMac17,1 上开发和测试） |
| macOS | 13 Ventura 或更高版本（声音需 14.2 及以上） | 12.3 Monterey 或更高版本 |

## 连接线

| 连接方式 | 可用带宽 | 效果 |
|---|---|---|
| **雷雳**（雷雳网桥） | 约 8–10 Gbit/s | 原生 5K 下 BC7 60 fps。2015 款 iMac 是雷雳 2：需要 Apple 雷雳 3（USB-C）转雷雳 2 转换器 + 雷雳 2 线缆 |
| **千兆以太网**，直连 | 1 Gbit/s | 桌面上为 BC7，画面变化多时为 BC1 或 HEVC |
| Wi‑Fi | 不稳定 | 两端默认关闭 |

直连时，macOS 会分配 169.254.x.x 地址，Bonjour 会自动找到 iMac。如果找不到：

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## iMac 推荐设置

1. Mac 面板 › **iMac**（或在 Viewer 中按 ⌘,）→ **应用推荐的节能设置…**（在 iMac 上输入密码）和 **登录时打开 Viewer**。
2. *系统偏好设置 › 用户与群组 › 登录选项* → **自动登录**（开启文件保险箱时无法使用）。
3. *系统偏好设置 › 安全性与隐私 › 通用* → 取消勾选睡眠或屏幕保护程序启动后 **要求输入密码**。否则唤醒后，iMac 的锁定屏幕会挡住 Mac 的画面。

## 合盖模式（MacBook）

接通电源时，macOS 可以让合盖的 MacBook 保持运行（Apple 的合盖模式）。**使用电池时，合盖总会让它进入睡眠**，除非设置 `pmset disablesleep 1`，而这需要管理员权限。

*Mac 能源 › 安装授权…* 只会写入一次 `/etc/sudoers.d/imaclink`（经 `visudo` 校验），且仅限以下两条命令：

```
<你的用户名> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

合盖模式只在传输期间让 Mac 保持唤醒。它会在 iMac 断开 2 分钟后、电量低于 20 %、严重过热以及退出应用时自动关闭；如果应用崩溃，下次启动时会恢复正常睡眠。*移除授权…* 会删除这条规则。手动全部恢复：`sudo pmset -a disablesleep 0`。

## 诊断

- 日志：`~/Library/Logs/iMacLink/Host.log`（Mac）和 `Viewer.log`（iMac）。
- Host 面板 › 高级 › **导出诊断信息…**：在桌面生成一个 zip，包含两端日志和一份摘要。
- 在 iMac 上按 **i**（或 ⌃⌥⌘I）：屏幕显示统计信息（档位、帧率、带宽、处理时间、音频缓冲）。

## 局限

- 这是原型，并未在所有配置上测试。如果运行不正常，请附上诊断 zip 提交 Issue。
- 虚拟显示器使用 CoreGraphics 的私有 API（`CGVirtualDisplay`），与 DeskPad 和 BetterDisplay 相同。macOS 更新可能使其失效。
- 声音需要 Mac 运行 macOS 14.2。不支持反方向的麦克风。
- iMac 键盘：⌘Tab、聚焦搜索、调度中心等系统快捷键会先被 iMac 拦截，Viewer 收不到。按键代码对应物理位置：两台 Mac 请使用相同的键盘布局。
- 网络唤醒只能通过以太网，且 iMac 需开启 `womp 1`（已包含在推荐设置中）。无法从 iMac 唤醒 MacBook。
- 镜像显示时，如果两块屏幕的比例不同，画面会被拉伸。

## 开发

从源代码构建、发布版本和测试工具：请参阅[英文 README](README.md#development)。

## 许可证

MIT，参见 [LICENSE](LICENSE)。© 2026 Lucas Aymard。
