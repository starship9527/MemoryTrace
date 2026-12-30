# 记忆回溯

用拍照作为「记忆凭证」的 iPhone 本地小工具：确认钥匙、门窗、电源等事项是否已经做好，每张照片自动带拍摄时间，可随时回看。数据全部保存在本机，不联网、不上传。

- 最低系统：iOS 26.0（使用 iOS 26 的 Liquid Glass 原生接口）
- 纯系统框架：SwiftUI + SwiftData + AVFoundation，无任何第三方依赖
- Bundle ID：`local.memorytrace`

## 目录结构

```
project.yml                      XcodeGen 工程描述（不手写 .pbxproj）
MemoryTrace/
  App/        入口、根页签、跨页签路由
  Models/     SwiftData 模型 + 首次启动的默认数据
  Services/   相机、照片存储、备份恢复、通知、触觉反馈
  Utils/      日期格式、查询、统计、水印、颜色
  Views/      记录 / 动态 / 清单 / 设置 / 相机 / 通用组件
  Resources/  Assets.xcassets（App 图标、强调色）
  Info.plist  权限文案与基础配置
.github/workflows/build-ipa.yml  GitHub Actions 云端 macOS 编译并产出未签名 ipa
```

## 怎么拿到 ipa

不需要本地 Mac：推送到 GitHub 后，Actions 里的 `build-ipa` 会自动在云端 Mac（`macos-26`，自带 Xcode 26）上编译，产物在 Actions 运行记录的 Artifacts 里，文件名 `MemoryTrace-unsigned-ipa`，下载解压即 `MemoryTrace-unsigned.ipa`。

手动触发：仓库页面 → Actions → 「构建未签名 IPA」→ Run workflow。

## 设计约定

- 液态玻璃只用在控件层和导航层：系统 Tab 栏 / 导航栏自动获得；另外手动使用 5 处——记录页拍照 FAB、确认页「保存确认」、清单页「全部确认」、相机快门与顶部切换控件、全屏看照片的关闭 / 删除。
- 其余按钮（确认页编辑 / 删除、完成摘要分享、设置页导出 / 清空）使用系统普通的 bordered / borderedProminent 样式，不占玻璃额度。
- 内容层（卡片、列表、设置分组、完成摘要卡片）一律使用不透光的系统标准材质，不使用玻璃。
- 清单的每日重置不需要定时器：清单项是否完成 = 当天是否存在对应的确认记录，跨过 0 点自然查不到。
