# 华为账号与会员

商业构建用 Account Kit 直接授权头像、昵称和 OpenID。Koma 将个人资料保存在本机的 Asset Store。首次升级需要重新授权一次，再由华为查询购买。退出清除本机资料和已核验的会员状态。华为系统登录与订阅管理由华为维护。

用户通过华为内购付款。Koma 向 IAP Kit 查询已购和未交付订单，以华为签名订单为依据。验签使用 [华为发布的 IAP 根证书](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/iap-verifying-signature)，校验签名、应用、商品和支付环境。Koma 应用权益后才确认交付。启动、回前台和恢复购买会重新查询华为。调度进程没有 IAP 所需的 UIAbilityContext，只能在当前系统华为账号一致时复用最近 24 小时的核验结果，且不超过套餐本身的有效期。到期、退款确认或退出后，仍保留用户偏好、私库配置和已下载内容。

## DevEco Studio

选中要构建的 Product，在项目 `build-profile.json5` 对应 Product 的 `buildProfileFields` 将 `KOMA_MEMBERSHIP_ENABLED` 设为 `true`，使用该 Product 的已有签名。Account Kit 使用模块清单里已配置的 `client_id`。GitHub Actions 使用独立的公开构建配置，会员开关关闭，权益直接开放。

华为开发者中心创建商品后，把 APP ID 与实际商品编号配置到 [products.json](../../entry/src/main/resources/rawfile/membership/products.json)。常规价格和币种使用华为返回值。目录为空时商业构建可以登录，会员中心没有可购买套餐。支持永久买断、自动续订和非自动续订。商品 `type` 使用华为的编号 1、2、3，非自动续订还需填 `durationDays`，自动续订还需填 `groupId`。已售商品下架时设 `forSale: false`，保留恢复购买所需的识别信息。开发构建的收银台仅允许华为沙盒付款。正式商品和价格由产品决定。

## 账号页

账号页提供账号状态、华为订阅管理、会员专用设置和独立的退出按钮。退出按钮使用与主要设置行同级的字号、主文本色和原生按钮底，确保操作清晰可辨。有效会员可打开「自动更新」和「自动备份到华为云」的原设置页。会员权益的完整对照在会员中心。隐藏会员标识的偏好保存在当前设备，按[备份清单](../../scripts/backup_settings_policy.json)中的本机偏好处理。标识开关的默认值、显示范围和到期行为以[会员标识约定](koma-rules.md#模块边界仅处理对应工作时选读)为准。

## 会员中心

从「更多」打开默认全高的半模态。套餐与展开状态留在会员中心，协议通过半模态内的独立页面打开，返回保留套餐、勾选和滚动位置。购买区固定在底部，权益表只说明现有功能差异。恢复购买与订阅管理继续使用原华为入口。购买页按华为 IAP 接入规范省略支付方式栏目，点击购买直接进入华为收银台。

本次新购买完成验单、发放权益和华为交付确认后，会员中心沿用原有退场动画，自动收起并返回「更多」。取消、购买失败、恢复购买和从订阅管理返回均保留面板。

「更多」的账号卡在再次选中该标签页时轮换阅读文案，停留期间保留同一句。轮换文案表达阅读氛围，入口的操作由「会员中心」按钮说明。有效期只显示在会员中心和账号页，按应用语言格式化。「更多」可预取当前账号的商品，打开半模态时直接显示已有目录，刷新不撤下已显示的套餐或购买栏。首次取回商品后的内容交接使用 ArkUI 布局动画。

有效订阅的当前套餐由华为验签后的商品 ID 确定，在可选套餐中默认勾选当前项。手动选择其他套餐后，协议页返回继续显示这次选择。连续包月和连续包年通过[华为订阅管理](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/iap-subscription-functions/)切换，生效时间以华为显示为准。现有订阅者可以单独购买终身权益，原连续订阅的续费仍由用户在华为关闭，会员中心和账号页保留管理入口。

会员中心和协议的首尾避让属于滚动内容，正文可以经过标题栏和固定购买区后方。固定购买区的半透明背景铺满半模态宽度，价格、按钮和勾选项使用正文的两侧安全边距，底部继续避让系统手势区域。展开和收起权益表时保留默认四行原有节点，由 ArkUI 动画过渡其余权益和下方内容。恢复购买结果用短提示显示，套餐列表和展开状态沿用原值。实际权益变化时只过渡受影响的购买区，保持列表可见项的位置。自动备份一行对照本地备份与额外保存到华为云，恢复已有备份的权限见[备份约定](koma-rules.md#书库自动化下载与备份)。

符合华为账号资格且商品实际带有免费推介促销时，才显示试用期和后续费用。

[内置会员服务协议](../../entry/src/main/resources/rawfile/membership/agreement.zh-CN.json) 为本地正文，无需网页或自建会员服务。正式启售前确认运营主体、协议生效日期、华为收银台的免费试用转付费及续费提醒流程。

技术边界以华为[购买流程](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/iap-integrate-purchase/)和[权益恢复流程](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/iap-delivering-products/)为准。

## 终身会员首发活动

华为内购的「临时价格调整」决定收银台实际扣款。华为文档记载商品查询返回常规价，237 的沙盒商品查询也实际返回过临时调整后的价格。打开会员中心时，从华为远程配置读取首发价、划线价和截止日。商品、人民币币种、活动时间及 IAP 返回价相符才显示活动信息。首次读取失败、参数被移除或活动到期时显示 IAP 返回的价格。正式版使用华为 SDK 的 30 分钟缓存间隔，活动结束时收起划线价及截止日。[华为商品查询](https://developer.huawei.com/consumer/cn/doc/harmonyOS-references/iap-iap/) · [读取远程配置](https://developer.huawei.com/consumer/cn/doc/app/remoteconfig-hos-arkts12-obtainconfig-0000002664883510/)

首次接入在 Koma 项目开通「开发与服务 → 增长 → 远程配置」。商业构建在 `entry/src/main/resources/rawfile/membership/remote-config-client.json` 读取华为客户端 SDK 的 `productId`、`appId`、`clientId` 和 `apiKey`。这是 Git 忽略的本机配置，使用项目设置的对应 SDK 字段，勿填服务账号私钥或管理 API 密钥。GitHub 公开构建不会初始化远程配置。[华为 SDK 接入说明](https://developer.huawei.com/consumer/cn/doc/App/remoteconfig-hos-arkts12-integratesdk-0000002665043402/)

终身会员卡在活动价旁直接显示划线价，下一行显示优惠截止日。

正式商业版读取字符串参数 `koma_membership_launch_offer`，调试包读取 `koma_membership_launch_offer_sandbox`，可以单独下发测试参数。没有活动时用 `{}`。活动值填写以下字段，并在华为内购同步配置同一终身商品的价格、生效区间和销售地区。两项配置都提交后，后续活动调整无需重发 App。

| 字段 | 内容 |
| --- | --- |
| `productId` | 终身会员的商品 ID |
| `currency` | `CNY` |
| `priceFen` | 首发价，单位为分，例如 7980 表示 ¥79.80 |
| `referenceMicroPrice` | IAP 常规价，单位为百万分之一元，例如 119000000 表示 ¥119 |
| `startsAt`、`endsAt` | 北京时间 `YYYY-MM-DDTHH:mm:ss+08:00`，开始时刻计入活动，截止时刻停止展示。午夜恢复常规价时，页面显示前一天为最后优惠日 |
