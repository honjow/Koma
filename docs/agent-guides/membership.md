# 华为账号与会员

商业构建用 Account Kit 直接授权头像、昵称和 OpenID。Koma 将个人资料保存在本机的 Asset Store。首次升级需要重新授权一次，再由华为查询购买。退出清除本机资料和已核验的会员状态。华为系统登录与订阅管理由华为维护。

用户通过华为内购付款。Koma 向 IAP Kit 查询已购和未交付订单，以华为签名订单为依据。验签使用 [华为发布的 IAP 根证书](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/iap-verifying-signature)，校验签名、应用、商品和支付环境。Koma 应用权益后才确认交付。启动、回前台和恢复购买会重新查询华为。调度进程没有 IAP 所需的 UIAbilityContext，只能在当前系统华为账号一致时复用最近 24 小时的核验结果，且不超过套餐本身的有效期。到期、退款确认或退出后，仍保留用户偏好、私库配置和已下载内容。

## DevEco Studio

选中要构建的 Product，在项目 `build-profile.json5` 对应 Product 的 `buildProfileFields` 将 `KOMA_MEMBERSHIP_ENABLED` 设为 `true`，使用该 Product 的已有签名。Account Kit 使用模块清单里已配置的 `client_id`。GitHub Actions 使用独立的公开构建配置，会员开关关闭，权益直接开放。

华为开发者中心创建商品后，把 APP ID 与实际商品编号配置到 [products.json](../../entry/src/main/resources/rawfile/membership/products.json)。该文件只包含公开的应用和商品标识。价格、显示名称和货币由华为返回。目录为空时商业构建可以登录，会员中心没有可购买套餐。支持永久买断、自动续订和非自动续订。商品 `type` 使用华为的编号 1、2、3，非自动续订还需填 `durationDays`，自动续订还需填 `groupId`。已售商品下架时设 `forSale: false`，保留恢复购买所需的识别信息。开发构建的收银台仅允许华为沙盒付款。正式商品和价格由产品决定。

技术边界以华为[购买流程](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/iap-integrate-purchase/)和[权益恢复流程](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/iap-delivering-products/)为准。
