# 安装到 iPhone（没有 Mac）

产物：`FishPocketRemote.ipa`（未签名，约 210 MB）
包名：`top.mmdl.fishpocket.remote`，主屏名字 **DSH Remote**，可以和 App Store 版同时装。

## 一、准备

- Windows 或 macOS 电脑
- 数据线
- 一个 Apple ID（免费即可）
- Windows 上先装 **iTunes**（Sideloadly 需要它的驱动）

## 二、用 Sideloadly 装

1. 下载 [Sideloadly](https://sideloadly.io/) 并安装
2. iPhone 用线连电脑，手机上点「信任这台电脑」
3. 打开 Sideloadly：
   - **IPA**：把 `FishPocketRemote.ipa` 拖进去
   - **Apple ID**：填你的
4. 点 **Start**，输入 Apple ID 密码（可能要双重认证的验证码）
5. 装完手机上：**设置 → 通用 → VPN与设备管理 → 开发者 App → 信任**

## 三、首次打开

App 名是 **DSH Remote**，打开就是连接页：

```
服务器地址：https://dsh.mmdl.top:3080/?token=<当前 token>
访问密码：  Qq123321123
```

- 地址必须带 `?token=`，整条贴进去
- 连上一次之后靠 cookie 保持，之后每次打开直接进
- token 在服务器上取：`/root/dsh/dsh-ios-pwa/show-url.sh`

## 四、签名有效期

| 账号 | 有效期 | 到期 |
|---|---|---|
| 免费 Apple ID | **7 天** | 重新用 Sideloadly 装一次（覆盖安装，数据还在） |
| 付费开发者账号 | 1 年 | 一年装一次 |

免费账号还有：同时最多 3 个自签 App、设备上最多 10 个 App ID。

## 五、可能踩的坑

### 安装报 `ApplicationVerificationFailed` / 证书问题

先删掉手机上已存在的同名 App 再装。同一个包名只能有一个签名。

### 报 entitlements 相关错误

这个包带了一些免费账号不支持的权限（App Groups、HealthKit、HomeKit、Sign in with Apple）。
Sideloadly 一般会自动去掉，如果它没去掉而报错：

1. Sideloadly → 左下 `Advanced Options`
2. 勾上 `Remove app extensions`（去掉手表 App 和分享扩展，明显更小也更好装）
3. 再试一次

### 装上但打开闪退

多半是 App Group 容器拿不到，代码里访问共享目录时崩了。
告诉我，我出一个**去掉 App Group 和扩展**的变体包。

### 7 天后图标点开没反应

签名过期了，重新装一次就好。

## 六、和 App Store 版的关系

| | App Store 版 | 这个包 |
|---|---|---|
| 包名 | `com.wsw.dsh-ios` | `top.mmdl.fishpocket.remote` |
| 引擎 | 跑在手机里 | **不跑**，连你的服务器 |
| 本机能力 / Mini Apps / 操控手机 | 有 | 无（探索页里已隐藏） |
| 语音 | 有 | 需要服务器上装插件 |

两个可以同时装着，互不影响。