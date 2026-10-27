# App Store 上架准备

本清单记录闭源转换后的待办事项，不表示应用已具备上架资格。当前版本保持 `1.0.2`，本次不修改播放功能。

## 源代码和权利

- [ ] 核对历史 ENO-M 相关代码、外部片段及素材的来源和许可证；如存在必须保留的声明或开源义务，应按原许可履行，不能由闭源声明覆盖。
- [ ] 核实 Bilibili 服务接入、内容展示、音频解析、下载和离线缓存的授权范围，必要时取得书面许可并准备审核证明。
- [ ] 核实图标内的小电视、字体及其他品牌相关元素的使用权；未经许可的元素应替换为原创设计。
- [ ] 核对 GitHub 仓库可见性与协作者权限。既有公开 fork、下载副本和历史授权不会因仓库私有化自动消失。

## 隐私与分发

- [ ] 开通有效的 Apple Developer Program 会员资格，在 App Store Connect 创建应用并配置发行签名。
- [ ] 提供可公开访问的支持页面和隐私政策页面；不能依赖私有仓库内的文件链接。
- [ ] 按实际行为梳理搜索、登录 Cookie、播放记录、备份文件及第三方网络请求，完成 App Privacy 披露。
- [ ] 核实所用系统 API 是否需要隐私清单及必需原因声明，按实际使用填写，不直接套用模板。
- [ ] 准备截图、年龄分级、应用描述、支持联系方式及适用的用户条款。
- [ ] 提供审核所需的可用测试方式、账号或演示材料，并如实说明第三方登录及媒体访问方式。

## 发布验证

- [ ] Archive 并验证发行包，先通过 TestFlight 检查安装、登录、后台播放、缓存清理及音频输出切换。
- [ ] iPhone Duo 适配尚未进行实机验证，仅供测试；提交前核实支持设备与实际布局表现。
- [ ] 解决授权、隐私和审核问题后再提交 App Review；不要将闭源转换视为审核通过保证。

## 官方参考

- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)：重点核对 5.2.1、5.2.2、5.2.3 及隐私相关要求。
- [App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/)
- [Privacy Manifest Files](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)
- [GitHub 仓库可见性说明](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility)
