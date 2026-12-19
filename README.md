# Focus Scout · 手柄巡检

用手柄打开设置、关闭弹窗，屏幕上的按钮还在，却一个也没选中。Focus Scout 会在 **Godot 4.8** 里自己尝试方向、确认与返回，找到这种纯鼠标测试容易漏掉的焦点丢失，并给出可一键回放的短路径。无需账号、网络、API Key 或实体手柄。

## 60 秒试用

1. 解压，用 Godot 项目管理器导入本目录的 **project.godot**。
2. **按 F5** 运行项目，默认会自动巡检 `res://demo/broken.tscn`。第一次应看到「发现焦点故障」。在这份菜单中，搜索找到 **↓ → 确认 → 确认**：从「开始」移到「设置」，打开弹窗，按「关闭」。回来时三个按钮可用、却没有焦点。
3. 点 **回放复现步骤**，观察真实菜单按步变化。最后一步不仅要再次触发故障，还要比对原记录的前、后状态签名。**↓ → 确认 → 返回**在例子中也是一条同长路径；工具不预写这两条路线。
4. 停止游戏，在编辑器右侧 **Focus Scout → 选择测试场景…** 选 `res://demo/fixed.tscn`，点 **运行焦点巡检**。这次应显示未发现故障。两例共用菜单代码；唯一行为差异，是修复版在关闭弹窗后给原按钮调用 `grab_focus()`。若面板不可见，可在「项目 → 工具」找回，或在项目设置的「插件」页启用。

## 接入自己的安全测试场景

- 将整个 `addons/focus_scout` 复制到**专用测试项目**并启用插件。只复制插件，不会附带演示；请在面板选自己的场景。
- 为待测菜单制作可反复重置的本地 `.tscn`。根必须是 `Control`，并显式加入持久分组 **focus_scout_fixture**。如果是继承场景，在最终被选择的场景根上也要显式标注；运行时 `add_to_group()` 不算执行许可。
- 把代表弹窗可见性的 `Control` 加入 **focus_scout_modal**。初始状态应确定。示范：[demo/menu.tscn](demo/menu.tscn)。
- 若同一画面背后的脚本状态会改变后续导航，在根脚本实现稳定的 `focus_scout_state_key() -> String`，例如 `return "%d:%s" % [current_page, advanced_mode]`。不要返回对象 ID、时间或随机值；若不提供，观察上相同的页面可能被合并并漏报。
- **先替换危险副作用**：实际联网、支付、删除、写存档、启动程序、跳转到真实游戏等。插件真的调用按钮，也会反复执行场景脚本！测试代码只在单独游戏进程中的 SubViewport 接收输入，不在编辑器内执行；但这是隔离 GUI 输入，**不是操作系统沙箱**。项目的 Autoload 仍会运行。不要用陌生项目或真实业务存档来试。

## 它报告什么，不报告什么

判定“故障”的边必须同时满足：动作前有标注的可见弹窗；动作后最后一个标注弹窗消失；等待两个 process frame 后焦点为空；测试场景还存在可见、未禁用、可聚焦的按钮。报告包含动作、发生前后的控件路径、可用按钮及搜索计数。修复时可在打开弹窗前记录焦点，关闭时确认该控件有效且可见，再调用其 `grab_focus()`。

工具用广度优先搜索逐个扩展输入，每个分支从重新实例化的菜单重走前缀；观察键综合焦点、可见控件、弹窗、按钮和可选的状态键。**最短**指在当前起点、六种动作、当前可观察状态和预算之内按动作数得到的最短路径，同长时只取一条。修复样例的图可穷尽；达到上限时返回 `bounded`，明确区别于 `clear`。默认最多 6 步、64 个状态、350 条候选边。

这验证的是**丢失焦点**，不声称手柄永远无法恢复，也不证明全游戏可访问性。只覆盖单 Viewport 的普通 Control 弹层和原生动作路由；暂不验证物理设备映射、摇杆轴、全局 Input 轮询、多窗口 Window/Popup、自绘控件或长动画。回放时为了给人看会放慢输入，含定时器的夹具可能与搜索时不同，此时不会误报为复现成功。

## 命令行 / CI

在项目目录执行；Windows 可用本地 Godot 的完整可执行文件路径代替 `godot`。Godot 4.8 的 `--no-header` 可去掉启动横幅。

```sh
# 默认故障样例返回 1（预期）。user:// 是 Godot 的项目用户数据目录
godot --headless --no-header --path . --script res://addons/focus_scout/cli.gd -- --scene=res://demo/broken.tscn --out=user://focus.json
# 比对同一故障的状态签名，返回 1
godot --headless --no-header --path . --script res://addons/focus_scout/cli.gd -- --scene=res://demo/broken.tscn --replay-report=user://focus.json
# 修复样例返回 0；下一条因限制为两步而返回 3
godot --headless --no-header --path . --script res://addons/focus_scout/cli.gd -- --scene=res://demo/fixed.tscn
godot --headless --no-header --path . --script res://addons/focus_scout/cli.gd -- --scene=res://demo/broken.tscn --depth=2
# 手填另一条等长路线，按最终边的规则判断；不读取旧签名
godot --headless --no-header --path . --script res://addons/focus_scout/cli.gd -- --replay=ui_down,ui_accept,ui_cancel
# 自动化回归：另一个完全不同布局的一步故障、上限、复现及未授权场景拒绝等
godot --headless --path . --import
godot --headless --path . --script res://tests/integration.gd
```

退出码：0 = 当前图未发现 / 指定路径未复现（按 JSON status 区分 clear 和 no_fault）；1 = 找到 / 复现；2 = 参数或运行错误；3 = 达到上限，不能判为通过。`--help` 可查参数。实测 JSON 例子在 [examples](examples)。

## 目录及许可

- `addons/focus_scout/plugin.*` 编辑器面板；`runner.*` 结果及可视回放；`cli.gd` 为 CI 入口。
- `driver.gd` 重置夹具、派发局部原生输入并观察状态；`explorer.gd` 执行搜索、去重、判定与精确回放。
- `demo/` 故障／修复对照；`tests/` 原生 Godot 回归及独立夹具。
- 原创代码和文档：[MIT](LICENSE)。随附的 Noto Sans CJK SC 字体子集：[SIL Open Font License 1.1（含来源和署名）](addons/focus_scout/assets/OFL.txt)。不包含 Godot 引擎。

### English

Focus Scout is a local Godot 4.8 editor plugin that finds when dismissing the final marked menu overlay leaves actionable buttons without a focus owner. Import the sample project, press **F5**, and replay the shortest observed action trace. Select **demo/fixed.tscn** from the editor dock for comparison. To test your own trusted menu, mark its Control root and overlays, isolate any external side effects, and run the same bounded search. Synthetic actions test the native GUI path, not physical hardware. A negative or bounded result is not general accessibility certification.
