# 九号调试

## iPhone 版下载与安装

在 [GitHub Releases](https://github.com/qwertyuiopoiuytre/NinebotDebug/releases) 查看 iOS 预览版。下载 `NinebotDebug.ipa` 后，可用全能签签名并安装到运行 iOS 16 或更新版本的 iPhone。

iOS 2.6.8 内置 Mz MIX 2024、Mz3 30、Mmax2 110P 和 MZ MIX 25 的 DIS 固件。原厂 TFT 固件仅适用于 Mz MIX 2024。Fz1 60（`26DA`）可显示车型，固件写入和回滚尚未适配。

[查看 iOS 源码与构建说明](ios/Sources/README.md)

面向 Mz MIX 2024 组合仪表的 Android BLE 工具，包含 Encryption2 认证、DIS/TFT
IAP 写入、固件回滚和常用诊断功能。

> 本仓库包含应用源码和界面实际引用的推荐 DIS/TFT 固件。实验开机图、
> 全屏动画和未引用的固件包不在仓库内。

## 支持范围

- 扫描 Ninebot BLE 广播，并支持无过滤扫描。
- Encryption2 身份读取、临时配对和缓存密钥认证。
- 从系统文件选择器加载自定义 DIS/TFT 固件，不限制固件文件大小。
- 将现有可靠固件归类为“推荐固件”，与自定义文件使用相同的 IAP 流程。
- 所有固件写入均需要两次独立确认。
- DIS 固件 IAP 写入与回滚。
- TFT 固件 IAP 写入与回滚。
- `WMDLB25FKA0960 v601` 与 `Z019CYX25E8C8297 v341` 的本地设备适配。
- 固件版本选择：`MZMIX2024` 与 `未测试固件`。
- V1 使用原电压源 `0xB1`；V2 使用与保护板一致的 `0x33` 电压源。
- 新增只修改速度显示的 `DIS_WMDLB25FKA0960_v601_speed.bin`。

推荐 DIS 列表最后一项为“恢复原厂固件”。推荐 TFT 只保留自定义视觉版与原厂恢复版。

## 当前版本

```text
versionCode 46
versionName 2.6.6
```

2.6.6 起，推荐 DIS 固件包含：

```text
MZMIX2024 仅写入速度解锁固件
```

该固件只解除速度显示上限，不包含时间电压或灯条修改。

固件下拉框提供：

```text
MZMIX2024 -> 原电压源 0xB1
未测试固件 -> 修正电压源 0x33
```

固件内定义：

```text
0xB1 = 177，rVrlaVoltage / vcu_sys_volt
0x33 = 51，交换数据属性索引，2 字节，单位 0.01 V
```

`0x33` 的属性记录位于 `0x20003238`，数据偏移 `0x66`，运行时地址
`0x20015B4E`；`sub_39030` 对该索引执行直接交换数据读取。

选择版本后，按钮会加载对应固件，并统一使用 `MZMIX2024` 前缀：

```text
MZMIX2024 写入原厂 + 时间电压 V1
MZMIX2024 写入原厂 + 未测试固件
MZMIX2024 写入显示解锁 + 时间电压 V1
MZMIX2024 写入显示解锁 + 未测试固件
```

## 不包含的内容

以下文件不会提交到 GitHub：

- APK、AAB 和 Gradle 构建缓存。
- Android KeyStore、签名密钥及 `keystore.properties`。
- BLE 抓包、车辆序列号、日志和个人数据。
- 未引用的固件、实验开机图和逆向分析生成资源。

“推荐固件”按钮会读取本仓库 `assets/` 中的推荐固件包。
“自定义固件文件”按钮使用 Android 系统文件选择器读取用户提供的文件。
自定义固件不需要复制到项目中。推荐固件目录位于：

```text
app/src/main/assets/
```

所需文件名和 SHA-256 参见
[`app/src/main/assets/README.md`](app/src/main/assets/README.md)。

## 构建

环境：

- JDK 17
- Android SDK 34
- Gradle 8.7

```bash
export JAVA_HOME=/path/to/jdk-17
export ANDROID_HOME=/path/to/android-sdk
./gradlew assembleDebug
```

Windows：

```powershell
$env:JAVA_HOME = "C:\path\to\jdk-17"
$env:ANDROID_HOME = "C:\path\to\android-sdk"
.\gradlew.bat assembleDebug
```

Debug APK 输出到：

```text
app/build/outputs/apk/debug/app-debug.apk
```

## 发布签名

仓库不包含签名密钥。发布签名可通过根目录下不提交的
`keystore.properties` 配置：

```properties
storeFile=/absolute/path/to/release.jks
storePassword=change-me
keyAlias=release
keyPassword=change-me
```

不要将 `.jks`、`.keystore` 或密码提交到 Git。

## 源码结构

```text
app/src/main/java/com/reawork/tftpatcher/
  VehicleHandshakeActivity.java  扫描、认证、固件选择与 IAP 操作
  VehicleBleClient.java          GATT、协议帧、OTA 与 RGB 属性
  NinebotEncryption2.java        Encryption2 会话加密
  NinebotTea.java                DIS/TFT OTA 容器加密
  PairingKeyStore.java           Android KeyStore 本地密钥保存
  SplashActivity.java            启动页
  ColorWheelView.java            RGB 色轮控件
```

## 安全说明

固件写入会影响车辆设备。提交前请确认目标板 ID、设备型号和固件包匹配。
本项目只随源码分发界面实际引用的推荐固件；使用自定义固件时应自行确认来源和权限。

项目历史中的自定义 TFT 启动钩子实验包已知可能导致 TFTAPP 无法完成启动，
并连带使仪表本地 BLE 服务不可用。该实验固件不属于源代码发行内容，也不要通过
GitHub Releases 分发。

## 许可证

应用源代码使用 [MIT License](LICENSE)。AndroidX/Material 组件及 Ninebot
相关名称、协议和固件仍归各自权利人所有。
