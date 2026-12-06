# Koma 会员服务

GitHub 公开产物使用 `default` 产品。会员开关默认关闭，全部功能直接可用。应用市场产物使用商业配置，账号、购买页面、服务调用和功能权益由同一个构建开关控制。

商业构建的有效 Pro 会话可使用非系统阅读超分模型、封面增强、定时追更及新章自动下载，并可继续配置其他类型的私库连接。系统超分、手动检查更新、手动下载、备份恢复和既有同步服务直接可用。免费额度按四种私库的已配置连接合计，首个连接任选协议，已有连接继续可用、可编辑。恢复出的历史连接按原备份恢复规则处理。到期或退出时保留原偏好、已有增强封面和下载队列，自动追更在再次取得权益后恢复。后台追更在独立进程用现有会话查询权益，任务仅在有效期内继续处理。

## 部署配置

会员服务使用 Node.js 24 或更新版本、SQLite 及 OpenSSL，在本机回环地址监听。正式环境通过 HTTPS 反向代理对外提供服务，应对登录和购买接口限流，并避免记录 Authorization、登录请求和订单正文。数据库应放在私有持久目录中，按数据保留政策备份。正式与沙盒各使用自己的数据库和身份密钥。服务会拒绝以另一应用或支付环境打开同一数据库。

| 环境变量 | 来源和用途 |
| --- | --- |
| `KOMA_ACCOUNT_CLIENT_ID` | Koma 的 OAuth 2.0 Client ID，可从应用 SDK 配置的 `oauth_client.client_id` 获取 |
| `KOMA_ACCOUNT_CLIENT_SECRET` | 可选的应用级 OAuth 服务端凭证。启用后还会通过授权码交换读取已授权资料 |
| `KOMA_HUAWEI_APP_ID` | Koma 的 APP ID |
| `KOMA_MEMBERSHIP_DB` | 私有 SQLite 文件路径 |
| `KOMA_MEMBERSHIP_IDENTITY_KEY` | Base64 编码且不少于 32 字节的随机服务端密钥。应长期保留，用于稳定的支付归属 |
| `KOMA_IAP_ENV` | `SANDBOX` 或 `NORMAL`，默认 `SANDBOX` |
| `KOMA_IAP_PRODUCTS` | 通过平台配置的商品 JSON 数组。为空时服务只提供账号与状态 |
| `KOMA_IAP_ISSUER_ID`、`KOMA_IAP_KEY_ID`、`KOMA_IAP_PRIVATE_KEY` | 开发者中心的 IAP 服务端 JWT 签名资料。私钥变量填写文件路径 |
| `KOMA_IAP_ROOT_CA` | 独立取得并验证过的华为 IAP 根证书文件路径，使用 [华为验签文档](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/iap-verifying-signature) 提供的根证书 |
| `PORT` | 回环监听端口，默认 `8780` |

启动命令为 `node server/membership/server.mjs`。商品使用 `id`、IAP 数字 `type` 和权益文本列表 `benefits`，商品可通过 `forSale: false` 停售并保留已购权益处理。自动续费需填写 `groupId`，非续期订阅需填写 `durationDays`。套餐价格直接读取华为返回的商品信息。生产启用自动续费时，同时配置单次开通的非续期商品。

客户端先获取一次性随机挑战，再通过 Account Kit 在同一次请求中获取 ID Token 与用户授权的头像昵称。客户端将原生返回的资料保存在本机，用于显示。服务通过华为公钥校验 ID Token 的签名、受众、期限和挑战，开通服务端资料权限后也可获取经校验的资料。下单时应用传递服务端签发的稳定账号标识。服务验证商品应用、环境和订单归属，事务提交权益后才确认发货。将 IAP V3 通知地址配置为部署地址的 `/iap/notification`。

可在正式回调地址配置后使用华为的 [测试服务端通知接口](https://developer.huawei.com/consumer/en/doc/harmonyos-references/iap-server-notifications-test/) 验证送达。即使尚未配置商品，加载华为 IAP 根证书的 `NORMAL` 服务也可验签并应答 `TEST`，无需下单。这项检查只覆盖正式回调地址与通知验签。实际权益须使用沙盒订单验证。

## 构建与联调

配置环境变量 `KOMA_ACCOUNT_CLIENT_ID` 和 `KOMA_MEMBERSHIP_API` 后，运行 `python3 scripts/build-membership-app.py --debug-hap` 验证开发签名包。正式签名和后台配置就绪后，运行 `python3 scripts/build-membership-app.py` 生成应用市场 APP。脚本在构建时写入 Client ID 和服务公开地址，随后恢复本地配置。服务端秘密仅由服务进程读取。开发签名包可通过 HDC 回环转发连接本地服务，正式包要求 HTTPS。

Koma 开发者服务账号可查应用记录。HarmonyOS 商品可通过 [PMS V2](https://developer.huawei.com/consumer/cn/doc/App/agc-help-pms-api-guide-0000002778987731/) 使用对应的 API 凭据管理。商户开通、签约、IAP 服务端私钥及沙盒账号需依照 [开通付费服务](https://developer.huawei.com/consumer/cn/doc/app/business-activation-0000001958955081/) 和 [沙盒测试](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/iap-sandbox/) 在开发者中心配置。正式商品信息和价格由产品决定。开发阶段只使用沙盒商品，购买前必须确认终端确实处在沙盒环境。

`node --test server/membership/server.test.mjs` 使用本地回环、内存数据库和隔离的支付供应商替身，使用临时 X.509 证书链验证回调通知的签名。真实登录和交易状态应分别由签名设备与官方沙盒验证。
