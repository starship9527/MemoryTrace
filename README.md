# 记忆回溯

一个自己用的 iPhone 小工具。出门前拍一下门锁、燃气灶，睡前确认窗户、电源有没有关好，照片自动带上拍摄时间，之后想不起来的时候翻一翻就行。

所有数据都留在手机里，没有账号，也不联网。

## 大概有些什么

- **随手拍**：打开就能拍，拍完直接存下来，可以起个名字，照片上会带时间水印。
- **清单**：把每天要确认的事情列成清单，一项一项拍。拍过的项会变绿，全部拍完可以点「全部完成」，会放个小烟花。每天零点自动重新开始。
- **动态**：按月历看之前拍过什么，也能搜。上面有两个统计，当月和当年各确认了多少次。
- **左滑**：记录和清单项都能左滑，出现「重命名 / 删除」或「重置」。继续往左滑一下可以直接触发最右边的操作。
- **备份**：可以把所有记录和原图打成一个 ZIP，通过系统分享存到别的地方；换手机或者重装之前恢复回来就行。
- 主题可以跟随系统，也能固定浅色或深色。界面用了 iOS 26 的 Liquid Glass。

## 环境

- iOS 26.0 及以上
- SwiftUI + SwiftData + AVFoundation，没引第三方库
- Bundle ID：`local.memorytrace`
- 当前版本：1.1 (17)

## 怎么打包

仓库里没有提交 `.xcodeproj`，用 XcodeGen 从 `project.yml` 生成。本地有 Mac 的话：

```bash
brew install xcodegen
xcodegen generate
```

不过平时更省事的方式是直接推到 GitHub。Actions 里的「构建未签名 IPA」会在云端 Mac 上编译，跑完在对应记录的 Artifacts 里下载 `MemoryTrace-unsigned-ipa`，解压就是 `MemoryTrace-unsigned.ipa`。也可以去 Actions 页面手动点一次 Run workflow。

这个包没有签名，装到手机上需要用自己顺手的签名工具处理一下。

## 数据说明

数据库在沙盒的 `Library/Application Support/default.store`，原图在 `Library/Application Support/Photos`。删掉 App，数据也会一起没掉，所以重要的东西记得先导出一份备份。备份 ZIP 只在导出时临时生成，App 不会在后台偷偷留存。

照片如果丢了，记录的文字还会保留。启动时会提示，也可以去「设置 → 更多 → 数据管理」里手动清理缺图的记录。

## 目录

```
project.yml                       XcodeGen 工程描述
MemoryTrace/
  App/         入口、根页签、主题
  Models/      数据模型和默认数据
  Services/    相机、照片、备份恢复、通知
  Utils/       日期、查询、水印等小工具
  Views/       记录 / 动态 / 清单 / 设置 / 相机
  Resources/   图标和强调色
.github/workflows/build-ipa.yml  云端打包
```
