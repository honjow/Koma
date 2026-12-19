# 华为账号与会员

## 构建与商品

商业构建在 DevEco Studio 所选 product 的 `buildProfileFields` 启用 `KOMA_MEMBERSHIP_ENABLED`，使用已有签名和清单的 `client_id`。GitHub 公开构建关闭会员入口，直接开放权益。该开关与华为云同步独立。

[商品目录](../../entry/src/main/resources/rawfile/membership/products.json)按华为实际 APP ID 和商品编号配置。目录为空仍可登录。永久买断、自动续订、非自动续订的 `type` 分别为 1、2、3。续订组用 `groupId`，非自动续订时长用 `durationDays`。下架设 `forSale: false`，保留恢复购买所需的信息。开发收银台只用沙盒。启售前核实[内置协议](../../entry/src/main/resources/rawfile/membership/agreement.zh-CN.json)、运营主体、生效日和续费提示。

## 账号页

- 「更多」的账号卡位于搜索下方，搜索时收起。整行可点。未登录用居中对话框、当前应用图标和完整「华为账号登录」按钮，遵守[登录视觉规范](https://developer.huawei.com/consumer/cn/doc/design-guides/id-0000001880001344/)。Account Kit 授权成功后同卡更新，点身份行进入账号页，金色胶囊进入会员中心。
- 头像、昵称、OpenID 和核验状态保留在本机安全存储。退出按钮独立，清除本机资料与会员缓存，不改系统登录或续订。有效会员可进入自动更新与云备份设置。隐藏 VIP 标识是本机偏好，开关本身保留标识，到期恢复显示。

## 会员中心

默认全高半模态，购买区固定并避让手势区域，正文可滚过上下栏后方。协议在面板内打开，返回保留套餐、勾选和滚动位置。刷新保留可用目录与展开状态。首发活动以外的价格和币种用华为返回值。只有符合条件且商品带试用时才展示试用和后续费用。

默认选中已核验的当前套餐。月付和年付在[华为订阅管理](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/iap-subscription-functions/)切换。购买终身权益不代用户取消续费。新购买在验单、发放权益和确认交付后自动收起。取消、失败、恢复购买或管理订阅返回均保留面板。

## 订单与权益

- 依据[华为购买](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/iap-integrate-purchase/)和[恢复流程](https://developer.huawei.com/consumer/en/doc/HarmonyOS-Guides/iap-delivering-products/)查询已购、未交付订单。用[华为 IAP 根证书](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/iap-verifying-signature)核证书链、签名、应用、商品和支付环境。叶证书公钥经 DER 导入 CryptoArchitectureKit，直接跨库传原生对象会导致进程退出。见[验单实现](../../entry/src/main/ets/membership/HuaweiPurchaseSignature.ets)。
- 启动、回前台和恢复购买时重新查询。调度进程只在系统账号一致时复用 24 小时内且未过期的核验结果。到期、退款或退出不删偏好、私库、已下载内容和译图缓存。已有[备份仍可恢复](data-and-sync.md#备份与恢复)。
- 失去权益时，停用受限开关、智控键订阅和本次自动翻译及译图显示。翻译设置、试译、单页和自动翻译使用相同权益。跨设备阅读接续的两端独立核实本机权益，冷启动等待账号校验。[权益测试](../../scripts/test_membership_entitlements.cjs)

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
