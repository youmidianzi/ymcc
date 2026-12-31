# 独立风扇控制与手机散热实验版

[有米电子 · 烟台　youmidianzi.com](https://youmidianzi.com/)　·　独立第三方工具，手动调节请留意温度，风险自担。

## 电脑和手机共用的风扇调节

- **电脑**　启动 YMCC，点首页顶部的风扇转速，或从托盘选「风扇控制」。点「授权读取」并确认 Windows 提示即可只读监测。要更改设置请点「授权调节」。如果手机已获本次性能授权，打开电脑风扇面板就能同步。
- **单独使用**　未启动 YMCC 时双击「风扇控制.cmd」仍可离线使用。先开的独立进程无法在运行中并入 YMCC，要双端调节，请先恢复自动、关闭独立面板，再从 YMCC 打开。只关闭浏览器页不影响控制窗口，退出主程序会关闭由它启动的配对和风扇窗口。
- **手机**　配对后单独授权，在「监测 → 散热与性能」里调节。同一次 YMCC 会话的两端共用一个散热进程，Windows 只需为本次控制进程提权一次。手机控制仍需在电脑单独同意。只读配对可看已有读数，不能调节。两端可交替操作，同时提交时只处理一条有效指令，过期设置要重新选择。
- **自动恢复**　由最后实际改变风扇增强量的一端维持手动增强。该端断开、撤权或约 20 秒没有刷新会尝试恢复原厂自动，另一端仅查看不会续期。重复提交相同增强量不会转交控制。
- **松手生效**　手机端选填，当次监测页确认后生效。拖动过程只改预览，温度与转速沿用电脑采样。释放后只提交一组增强量，写入期间锁定操作并核对固件反馈。读回不一致时只补读，不补写。切到后台、失联、加载预设或回读未确认会关闭快捷调节。关闭开关不等于恢复自动，请点「恢复自动」并检查档位。
- **温度保护**　保留固件 CPU 温控点、传感器缺失及反馈异常保护。型号以 AA16250 结尾的测试机额外以 GPU 87°C 作为交还自动控制的保护阈值，其他型号不照搬。仅做模拟验证。
- **独立 / 同组 / 全部**　每路单独设置，或联调固件明确关联 CPU、GPU 的同组风扇，也可同步全部。共用及未标明的通道不跟随 CPU 或 GPU 组。通道号按固件顺序排列，不代表物理位置。转速旁的百分比仅在固件最高转速可信时显示。增强量与实际转速占比不等价。
- **个人模式**　每个布局最多保存 24 个模式。电脑存于 `%LOCALAPPDATA%\YMCC\FanModes`，手机存于当前浏览器和连接地址下，换地址、端口或清理站点数据会影响可见性。两端不互传。型号、风扇编号顺序及分组须匹配。模式只记录增强量，不保存身份数据、性能档、G 或 TCC。载入后需手动应用并确认。
- **恢复**　确认后下发一组数值并核对每一路回读。遇到部分写入失败、已知 CPU 温控点触发或必要的传感器读数丢失，会暂停增强并尝试交回原厂档。程序不能替代固件过热保护。请优先手动恢复自动并核对转速，避免多个工具同时控制。

桌面「YMCC 手机遥控」默认仅提供监测和灯光。额外的性能权限仅对当前配对生效，可从电脑窗口撤销。电脑端更新后，需要重新打开手机遥控窗口并刷新手机页。毋须重启灯光服务。

## A51 按实测转速验证

电脑从 YMCC 首页打开「散热与性能」，点「授权调节」。拖动需要增强的风扇。若右侧主按钮显示「先切回平衡 · 保留选值」，点一次只恢复原厂平衡档，不发送风扇增强量。确认档位与选值后，点「应用并验证转速」并确认。左侧「按固件回读应用」单独使用严格校验。两种方式不会自动互相重试。验证方式不保存进预设。匹配的 AA16250 在电脑另行授权后，手机也可按界面提示应用并验证转速。

- **适用范围**　仅为实测的 Alienware 16 Area-51 AA16250、主板 0XMYXD、BIOS 2.9.0、Core Ultra 9 290HX Plus、四路 CPU/CPU/GPU/GPU 提供此选项。还需要插电、原厂平衡、四路原增强量为零、温度与转速读数完整，且能读取受支持的温控范围。请先等负载稳定。
- **观察什么**　百分比是增强请求。只有每个选中的风扇连续两次达到提速条件，才显示「转速已验证」。两帧基准取较高值，提速至少 200 RPM 且至少为基准的 8%，还须超过未选通道最大增幅至少 100 RPM。只对非零通道各发送一次。整机负载也会影响转速，测得提速不能证明精确百分比，四路全选时没有对照通道。
- **运行中**　保持窗口和授权有效。约每秒复核一次。当前增强期间仅允许结束增强、恢复平衡，重新调整请先恢复平衡。增幅低于基准的 4% 或不足 100 RPM、任一路跌至基准七成以下、反馈冲突、读数或交流供电丢失、电脑面板约 5 秒无响应、退出控制时，将尝试恢复原厂平衡并核对档位。其他软件已切出手动档时停止接管。
- **保护**　本选项以 CPU 95°C 与当前固件温控点减 5°C 取较低值，GPU 80°C 为暂停条件。这些是此项测试的提前退出条件，不会改动温控点。验证失败不会重发增强指令。若找不到原档位、固件不响应或进程被强制终止，无法保证恢复。请查看实际转速及档位，必要时在 AWCC 重新选择「平衡」。
- **离线检查**　用 Windows PowerShell 运行 `app/tests/a51-rpm.ps1`，仅使用模拟数据。

## A51 桌面智能曲线与只读功耗

- 由「散热与性能」进入，曲线沿用上述实测验证的机型、供电、传感器、温控保护和接管限制。无调节授权时仅可编辑预览。手机不能发起曲线。启动、载入和保存均不会自动接管。自定义曲线和原有定值模式分开保存。
- 每路有五个可调节点。CPU 温度轴为 50、62、72、82、92°C，GPU 为 38、48、58、68、78°C。各路增强请求在 35% 到 100% 之间非递减，节点间线性插值，超出两端取端点值。曲线中的「均衡」是编辑模板，原厂「平衡」是固件档位。预览给出目标值，运行时显示限速后的请求值。真实效果看 RPM。
- 首次启用仅在原厂平衡档下验证四路实际提速。后续仅发送变化的通道，两次调整至少间隔 3.5 秒。需求上升至少 4 个百分点时，每次最多上调 18 点。某路累计上调至少 9 点后，8 秒内要连续两次测到比本轮提速前多至少 80 RPM。超时尝试恢复原厂平衡，不重发提速指令。
- 需求连续低至少 5 点满 15 秒，才允许每次回落 4 点。CPU 达到 82°C 或 GPU 达到 68°C 时，相应通道暂停回落。退出阈值见上一节。固件接管、程序失联或读数异常时，先核对原厂档位和转速。无法保证断电、操作系统卡死或控制进程被强行终止时执行恢复。
- 功耗只用于显示，不参与风扇决策。CPU 封装取自本机 Windows Energy Meter 的 RAPL_Package0_PKG，按[微软 EMI 能量单位](https://learn.microsoft.com/windows/win32/api/emi/ns-emi-emi_channel_measurement_data)和采样时间差换算，并核对性能计数器的平均值。GPU 沿用主程序读数。缺测、超时或计数器异常时留空，不推测整机总功耗。没有改变功耗上限或 CPU 温控点。
- 验证状态为实机只读监测通过，动态调速与恢复为模拟验证。可在 app 目录下用 Windows PowerShell 运行 `tests\a51-curve.ps1`、`tests\curve-desk.ps1`、`tests\a51-recovery.ps1 -Curve -Scenario cooldown`。首次真机启用需人在场明确确认。

## 星刃 A15 现场验证

仅对 Alienware 15 DA15260 移动机型、主板 0N99DK、BIOS 1.5.0 开放本地测试。还要匹配固件平衡档、通道 50 与 51、CPU 和 GPU 的关联、温控范围和转速参考值。其他配置保留监测。连接不写入，手机不能发起验证。只有电脑面板上单独确认的项目会短暂控制硬件。

- **开始条件**　接电、原厂平衡、两路增强量均为 0，温度和反馈完整，CPU 低于 70°C、GPU 低于 65°C。验证时保持空闲。手动增强期间如失去交流供电、反馈丢失、CPU 达到 90°C 或更低的固件温控点、GPU 达到 80°C，程序将尝试交还原厂自动。这些数值是本测试版的保守保护条件。
- **验证 G 模式**　尝试从 160 切至 171 并读回，再尝试回到 160。不触发独立的 Game Shift 翻转，验证范围限于 G 散热档。
- **验证双风扇**　暂时切至自定义档，指定共享风扇 01 增强 25%、风扇 02 增强 30%，检查两个不同的回读，再尝试恢复原厂平衡。百分比代表增强量。请另行观察 RPM 确认实际机械响应。
- **智能曲线内测**　仅在双风扇验证通过、本机处于上述空闲平衡条件且用户在电脑确认后启用。CPU 和 GPU 分别用 5 个温度点做线性插值，两颗风扇同步取较高的需求。草稿只保存在本机，下次打开仍须重新确认。手动增强可分别设置两颗风扇。
- **运行核对**　至少间隔 3.5 秒才重新调节，较低需求持续 15 秒后才允许逐步降速。启动及明显提速后需在 8 秒内连续两次读到对应转速比基线高至少 80 RPM。未确认提速、失去供电、温度触发保护、控制窗口失联时尝试恢复原厂平衡。外部改档时停止接管。手机可查看状态或请求恢复平衡，不能启动曲线。现场复测前暂不用于无人值守。
- **判定**　须确认目标及恢复后的平衡档和原始增强量才开放本项。没通过的项目保持关闭，不自动重试。恢复未确认时程序锁定验证，请立即在 AWCC 检查档位与风扇。系统强制关机或进程被强制终止时无法保证自动恢复。
- **使用**　通过后，电脑和已授权的手机可控制已验证项目。A15 手机采用点应用确认，关闭 G 或将手动增强恢复为自动后才能使用另一项。退出控制进程清除验证结果。G 散热档与其他机型一样不会因断开自动关闭。普通预设、CPU 温控修改、单通道直接写入和灯光控制均不开放。

## 兼容条件

[TCC-G15 的支持清单](https://github.com/AlexIII/tcc-g15#target-platform)来自用户反馈，列出部分 G15、Alienware m16 R1、16X Aurora、18 Area-51 AA18250 等机型。清单不能证明所有 G16 或 AA16250 支持各项功能。YMCC 自行实现 Windows WMI 适配，未打包该项目的程序和源码。

在程序目录双击「检查散热兼容性.cmd」。只读报告不包含序列号。报告只说明检测时固件公布了什么。写入后必须看固件回读，仍需在目标电脑上核对实际行为。

| 功能 | 开放条件 | 处理方式 |
| --- | --- | --- |
| 硬件发现 | Dell / Alienware 笔记本，唯一的 AWCCWmiMethodFunction，通道表有效 | 不根据灯光预览机型推测，读取实际风扇编号，最多 8 路 |
| 性能档 | 当前档可辨认，找到原厂平衡档和写入方法 | 分开处理传统档和 USTT，仅开放当前表列出的已知普通档以及固件确认的平衡档 |
| G 模式 | 固件公布 G 档、当前已在 G 档，或 G15/G16 有有效 Game Shift 反馈 | 选择 G 散热档 0xAB，验证档位回读。单独显示 Game Shift，不盲目翻转该标志。不能保证重现 F6 对 CPU/GPU 功率的所有附加动作 |
| 风扇增强 | 原厂普通档或本次接管的自定义档，各路 RPM 与增强值可读，CPU 与固件列出的 GPU 温度有效，已知 TCC 可核验 | 按固件通道控制。增强量 0–100%，0% 仍可运转，无法指定绝对 RPM。G 档、外部自定义档或反馈缺失时不接管 |
| CPU TCC | TccControl 能读出合理的上限、偏移范围和当前偏移 | 触发温度等于上限减偏移，固件回读一致后确认。GPU 仅监测，离线试调值不作为硬件范围 |

兼容探测覆盖部分旧 G3、G5、G7、Alienware 13/15/17、M 系列及其他可确认是 Dell 移动设备的型号。名称只决定探测资格。风扇适配不依赖 AlienFX。使用[另一套 SMM 接口](https://docs.kernel.org/hwmon/dell-smm-hwmon.html)的老设备如没有适用的 AWCC WMI 接口，当前不能手动调节。没有按型号猜寄存器、套用固定转速或温度墙。

## 手机使用与恢复

1. 在可信局域网配对。电脑确认手机身份后，单独点「允许这部手机调节散热与性能」，核对提示。若未启动散热控制进程，按提示确认 Windows 管理员授权。授权本身不切换档位。
2. 先记录当前档位、TCC 原偏移和转速。避免 AWCC、TCC-G15 及其他工具同时对同一设置写入。点手机「监测 → 散热与性能」，默认拖动仅预览，点应用并确认才发出对应请求。未知或当前不允许的项目隐藏。可用档位名称依据协议显示，可能与厂商界面的说法不同。
3. 关闭 G 会尝试恢复启用前的普通档，从其他软件开启的 G 默认回平衡。开启或关闭时系统可能短暂停顿。G 与原厂档、TCC 偏移会保留，退出前可手动选回原档和原偏移。手机不写 GPU 温度墙、电压、功率限制或固定转速上限。
4. 结束风扇增强请先点「恢复自动」。手机设定的增强在停止刷新约 20 秒、撤权、断开或关闭遥控窗口时尝试恢复原厂档。电脑设定的增强在断开电脑控制或关闭风扇面板时尝试恢复。系统休眠、强制终止进程、驱动失常或外部工具接管时无法保证恢复。若未确认，请立即在电脑核对温度、风扇和原厂档位，必要时用原厂工具恢复。
5. 设备状态变化会拒绝旧命令。未收到确认时请核查电脑状态，程序不会重发命令。授权和设置分开处理，撤销授权不撤销已下发的固件配置。

## 设计与验证

- Windows 配对服务不向手机开放 WMI。授权进程只通过一次性本机会话接收固定操作、通道序号、数值和状态版本。每次操作前再次读取固件，核对权限和状态。未授权、过期、重复或超范围的请求由本机拦截。
- 参考 [Linux 内核的 Dell AWCC WMI 说明](https://docs.kernel.org/wmi/devices/alienware-wmi.html)、[TCC-G15 接口行为](https://github.com/AlexIII/tcc-g15/blob/master/src/Backend/AWCCWmiWrapper.py)、[AlienFan 的 TCC 方法](https://github.com/T-Troll/alienfx-tools/blob/master/alienfan-tools/alienfan-SDK_v2/alienfan-controls.h) 和 [Dell 关于性能键和 TCC 的说明](https://www.dell.com/support/kbdoc/en-us/000123108/maximizing-your-gaming-performance)。TCC-G15 名称里的 TCC 指 Thermal Control Center。CPU 的 TCC Offset 是另一项固件能力。
- 运行 `powershell.exe -NoProfile -File app/mobile/FanPanel.ps1 -CheckOnly` 可检查独立窗口的单路、四路、联调和模式切换，使用模拟数据。
- Windows PowerShell 5.1 运行 `app/mobile/test-board.ps1` 检查模拟固件。运行 `node app/mobile/test.mjs` 检查模拟配对、操作和回读，设置环境变量 `YMCC_TEST_IDLE=1` 额外验证 20 秒超时。运行 `node app/mobile/browser-check.mjs` 仅在独立 Edge 中测试模拟页面。这些测试不会给真机发指令。
- AA16250（BIOS 2.9.0）实机记录（2026-12-29）　在 AWCC 后台退出、Dell TechHub 暂停时，用户手动确认四路增强请求 37/37/38/38，约 23 秒后读到 3562/3367/3621/3420 RPM。另一次只选 CPU 两路 39/39/0/0，约 23 秒后读到 3627/3407/2219/2031 RPM。两组固件增强量均仍报零。仅确认这台样机的转速响应，未证明必须停止原厂软件，也不能据此推断其他机型。
- AA16250（BIOS 2.9.0）实测能读四路转速。电脑手动提交后曾观察到所选风扇转速上升，但在手动档连续六次读到的增强量都为 0，严格校验失败后已读回原厂平衡。不能据此确认给定百分比生效，也不能推断所有固件都存在这个表现。其他机型仍需单独验证。
- 电脑面板区分增强量目标、固件回读与实测转速。AA16250 四路校验只提交一组，遇到不一致时在手动档内最多读六次，保留回退前的样本。温度、权限、档位和超时检查仍有效。回读不符时应核对当前档位，避免反复应用。
- 联调时可在本机以 `Start-Remote.ps1 -Fans -ObserveFans` 启用会话内回执。仅记录最近一次风扇请求、核对过程和转速读数，不含配对凭据。普通启动不创建该观察区，不落盘，不随手机状态传出。

## CPU 温控点的核对方式

只读监测和调节分别授权。启动、连接、保存预设、恢复平衡都不会写入 CPU 温控点。手机和电脑共用同一个本机控制器，调节前需确认，提交后读回偏移量。实际可选值取自当前固件的上限和偏移范围。下表为处理器规格核对值，不代表推荐目标，也不代表这些型号都已实机验收。

- Intel 标注 105°C 的已核对型号包括 [290HX Plus](https://www.intel.com/content/www/us/en/products/sku/245960/intel-core-ultra-9-processor-290hx-plus-36m-cache-up-to-5-50-ghz/specifications.html)、[275HX](https://www.intel.com/content/www/us/en/products/sku/242293/intel-core-ultra-9-processor-275hx-36m-cache-up-to-5-40-ghz/specifications.html)、[285HX](https://www.intel.com/content/www/us/en/products/sku/242297/intel-core-ultra-9-processor-285hx-36m-cache-up-to-5-50-ghz/specifications.html)、[270HX Plus](https://www.intel.com/content/www/us/en/products/sku/245961/intel-core-ultra-7-processor-270hx-plus-30m-cache-up-to-5-30-ghz/specifications.html)、[265HX](https://www.intel.com/content/www/us/en/products/sku/242294/intel-core-ultra-7-processor-265hx-30m-cache-up-to-5-30-ghz/specifications.html)、[255HX](https://www.intel.com/content/www/us/en/products/sku/242292/intel-core-ultra-7-processor-255hx-30m-cache-up-to-5-20-ghz/specifications.html)。
- Intel 标注 100°C 的已核对型号包括 [240H](https://www.intel.com/content/www/us/en/products/sku/241653/intel-core-7-processor-240h-24m-cache-up-to-5-20-ghz/specifications.html)、[258V](https://www.intel.com/content/www/us/en/products/sku/240957/intel-core-ultra-7-processor-258v-12m-cache-up-to-4-80-ghz/specifications.html)、[14900HX](https://www.intel.com/content/www/us/en/products/sku/235995/intel-core-i9-processor-14900hx-36m-cache-up-to-5-80-ghz/specifications.html)、[13980HX](https://www.intel.com/content/www/us/en/products/sku/232138/intel-core-i913980hx-processor-36m-cache-up-to-5-60-ghz/specifications.html)、[13900HX](https://www.intel.com/content/www/us/en/products/sku/232171/intel-core-i913900hx-processor-36m-cache-up-to-5-40-ghz/specifications.html)、[14700HX](https://www.intel.com/content/www/us/en/products/sku/235997/intel-core-i7-processor-14700hx-33m-cache-up-to-5-50-ghz/specifications.html)、[13950HX](https://www.intel.com/content/www/us/en/products/sku/232149/intel-core-i913950hx-processor-36m-cache-up-to-5-50-ghz/specifications.html)、[13700HX](https://www.intel.com/content/www/us/en/products/sku/232166/intel-core-i713700hx-processor-30m-cache-up-to-5-00-ghz/specifications.html)、[14650HX](https://www.intel.com/content/www/us/en/products/sku/235996/intel-core-i7-processor-14650hx-30m-cache-up-to-5-20-ghz/specifications.html)。

按完整型号核对。若固件上限更低，则采用固件范围。若上限高于核对值、型号未列入、当前温度或偏移量缺失，则不开放温控点写入。写入前重新核对型号、上限和范围，读回不符时不自动重发。硬件返回的原始值只用于读数和保护，不能换一个上限继续套算原偏移量。星刃 A15 保持温控点只读。离线试调沿用示例机的模型，不向硬件发送设置。
