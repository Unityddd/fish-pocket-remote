# Fish Pocket Remote Edition

在原项目（MIT，`Copyright (c) 2026 imsai-sh`）基础上改的**纯远程模式**分支：
App 里不启动 DSH 引擎，直接连一台已经在跑的 DSH 服务器。

---

## 改了什么

| 文件 | 改动 |
|---|---|
| `app/DshIOS/Core/RemoteDSH.swift` | **新增**。启动地址存 UserDefaults，门禁密码存 Keychain；`makeClient()` 造出对得上这台服务器的 `EngineClient` |
| `app/DshIOS/Core/EngineClient.swift` | 加了 `gatePassword`。连接前先 `POST /_login` 换 `dshgate` cookie，再带着它去 `GET /?token=` 换 DSH 的会话 cookie；之后每个请求两个 cookie 一起发 |
| `app/DshIOS/NodeEngine.swift` | `start()` 加了远程分支：没配地址就停在连接页、**本机引擎一次都不启动**；配了就发 `.running(url, generation:)`，后续流程和本机引擎完全一样。另加 `startRemote()` 供连接页调用 |
| `app/DshIOS/DshIOSApp.swift` | `RootView` 未配置时显示 `RemoteConnectView`，配置后走原来的 `engineContent` |
| `app/DshIOS/Views/RemoteConnectView.swift` | **新增**。填地址 + 密码，先验证再保存 |
| `app/DshIOS/Views/DrawerView.swift` | 远程模式下隐藏桌宠、Mini Apps、操控手机三行（它们依赖本机引擎） |
| `.github/workflows/remote-ipa.yml` | **新增**。GitHub Actions 出未签名 `.ipa` |

### 为什么能这么改

`EngineClient` 本来就是「URL + token → 换 cookie → `POST /api/<method>`」，和浏览器访问 DSH 用的是同一套协议。
整个 App 只有一处构造它（`AppModel.init`），所以只要把 `launchURL` 换成远程地址、不让本机引擎起来，其余全部照旧。

### 门禁为什么要两步

服务器前面有密码门禁时，`GET /?token=` 在没登录前返回的是登录页，不是 303。
所以先 `POST /_login`（表单 `password` + `next=/`）拿 `dshgate` cookie，再带它去换 DSH 的 cookie。
没有门禁的服务器（直接跑 `dsh web`）留空密码即可，走原来的单步流程。

---

## 出包：GitHub Actions

1. 在 GitHub 建一个**空仓库**（私有仓也可以，免费额度 2000 分钟/月；公开仓不限额）。
2. 本地（或这台服务器上）推上去：

```bash
cd fish-pocket-main
git remote add origin git@github.com:<你的账号>/<仓库名>.git
git push -u origin main
```

3. 打开仓库的 **Actions** → 左边选 **Build Remote IPA** → 右边 **Run workflow**。
   或者直接推 `main` 也会自动跑（改了 `.md` 和 `docs/` 不触发）。

4. 跑完在 Actions 那一次的页面底部 **Artifacts** 下载 `FishPocketRemote-ipa`，里面是 `FishPocketRemote.ipa`。

**耗时**：首次 30–60 分钟（要拉 nodejs-mobile、Python、FFmpeg，编译 libgit2，装引擎依赖）。之后 Actions 有缓存也不多，基本都是这个量级。

**失败怎么办**：workflow 会把 `build.log` 一起传上来（`build-log` artifact）。把日志发我，或者直接把报错那几行贴过来。

---

## 侧载到 iPhone（没有 Mac）

用 **Sideloadly**（Windows/macOS 免费）：

1. 电脑装 [Sideloadly](https://sideloadly.io/) 和 iTunes（Windows 需要 iTunes 提供驱动）。
2. iPhone 用数据线连电脑，信任这台电脑。
3. Sideloadly 里选设备 → 把 `FishPocketRemote.ipa` 拖进 IPA 框 → 填你的 Apple ID → Start。
4. 首次装完，手机上要去 **设置 → 通用 → VPN与设备管理** 信任你的开发者证书。
5. 打开 App，填服务器地址和密码。

### 签名有效期

| 账号 | 有效期 | 到期怎么办 |
|---|---|---|
| 免费 Apple ID | **7 天** | 重新用 Sideloadly 装一次（覆盖安装，数据还在） |
| 付费开发者账号（$99/年） | 1 年 | 一年装一次 |

免费账号还有两个限制：最多同时装 3 个自签 App、每个 App 最多 10 天不重启会失效（重装即可）。

### 和 App Store 版本共存

原版包名是 `com.wsw.dsh-ios`，这个分支没改包名，所以**不能和 App Store 版同时装**。
Sideloadly 在签名时可以填一个自己的 Bundle ID（比如 `top.mmdl.fishpocket.remote`），这样两个能共存——但 App Group 之类的权限会被改，属于预期内。

---

## 第一次连接

App 打开就是连接页，填两样：

```
服务器地址：https://dsh.mmdl.top:3080/?token=<当前的 token>
访问密码：  Qq123321123
```

- 地址必须是**带 `?token=` 的整条**，就是 `dsh web` 启动时打印、或者 `/root/dsh/dsh-ios-pwa/show-url.sh` 给出的那条
- 服务器重启后 token 会变，但**连上一次之后靠 cookie 保持，不用再填**
- 密码就是门禁那个密码，没有门禁就留空

连上之后：会话列表、对话、工具调用、审批、模型选择、定时任务、插件管理，全部走服务器那台。

---

## 这个分支下用不了的功能

因为本机引擎不启动了，下面这些依赖它的功能不工作（探索页里已经把前三项隐藏）：

| 功能 | 原因 |
|---|---|
| 本机能力（日历、健康、照片、提醒） | 靠本机引擎的 `ios-native` 插件 |
| Mini Apps | 靠本机引擎的发布流程和 `fishapp://` 协议 |
| 操控手机（iCTRL） | 靠本机 App 的屏幕操作 |
| 桌宠、内置浏览器 | 同上 |
| 手表、小组件、灵动岛 | 状态来自本机引擎 |
| 语音通话 | **可以救**：把那两个插件装到服务器上（见下） |

### 想恢复语音通话

`engine/plugins/ios-call`、`engine/plugins/ios-speech`、`engine/plugins/ios-voice-message` 是标准的 DSH 插件，
可以装到服务器上的 DSH 里（服务器上已经有 `/root/.dsh/profiles/web/` 这套 profile 机制）。
装完还要在服务器上配火山引擎的 Key。这块没做，属于下一步。

---

## 上游怎么更新

这个分支是从上游某个快照改的，没有 remote 关联。想跟上游同步：

```bash
git remote add upstream <上游仓库地址>
git fetch upstream
git merge upstream/main   # 冲突大概率只在 EngineClient / NodeEngine / DshIOSApp 这三个文件
```

改动集中在三个文件，冲突范围可控。
