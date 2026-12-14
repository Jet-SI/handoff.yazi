[English](./README.md) | 简体中文

# handoff.yazi

![macOS](https://img.shields.io/badge/macOS-151b23?logo=apple&logoColor=white)
[![Test on macOS](https://github.com/Jet-SI/handoff.yazi/actions/workflows/test.yml/badge.svg?branch=main)](https://github.com/Jet-SI/handoff.yazi/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/Jet-SI/handoff.yazi)](https://github.com/Jet-SI/handoff.yazi/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-298477)](./LICENSE)

在 macOS 的 [Yazi](https://yazi-rs.github.io/) 里复制文件、用隔空投送分享，或通过 SSH 上传和下载文件。

试试用空格选中几个文件，按 `\c`，切到 Finder 后按 ⌘V 粘贴。没有选中项时，插件会使用光标下的文件或目录。

![在 Yazi 中选中两个文件，按 `\c` 复制，再到 Finder 按 ⌘V](./docs/copy.gif)

<details>
<summary>查看 ZIP 分享和 SSH 上传演示</summary>

**把多个文件压缩后粘贴到聊天草稿**

![用 ZIP 发送多个文件](./docs/zip.gif)

**选择 SSH 主机和目录，上传后复制远端路径**

![选择主机、预览子目录、返回上级并确认上传](./docs/ssh.gif)

</details>

演示取自 Yazi 的实际终端输出。Finder 和聊天窗口为粘贴示意，SSH 示例使用模拟主机和本地 rsync。

## 安装

请使用 macOS 和版本匹配的 `yazi`、`ya`。快捷键已在 Yazi 26.9.1 验证。

```sh
ya pkg add Jet-SI/handoff
cfg="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
bash "$cfg/plugins/handoff.yazi/assets/setup.sh"
```

安装脚本会检查依赖，征得同意后才添加快捷键。重启 Yazi，按 `\` 查看可用操作。也可以把[键位模板](./assets/keymap.toml)里需要的条目复制到 Yazi 的 `keymap.toml`。

- 新建键位文件无需 Python。已有键位文件时，脚本会用 Python 3.11+ 检查重复动作和快捷键冲突，只追加缺少的条目。如果系统没有合适的 Python，或 `prepend_keymap` 使用内联数组，脚本会保留原文件并显示模板位置，供手动添加。
- **复制、压缩和分享**使用 Swift 与 AppKit。缺少开发工具时可运行 `xcode-select --install`。安装时可选择预编译剪贴板和隔空投送程序。跳过后，首次使用时会提示编译，可能需要几秒。
- **打开方式和远程同步**需要 `fzf`、Zsh，可用 `brew install fzf` 安装选择器。远程同步还需要本机有 SSH、rsync，远端也要有 rsync。

<details>
<summary>通过 Git 手动安装</summary>

```sh
cfg="${YAZI_CONFIG_HOME:-${XDG_CONFIG_HOME:-$HOME/.config}/yazi}"
git clone https://github.com/Jet-SI/handoff.yazi.git "$cfg/plugins/handoff.yazi"
bash "$cfg/plugins/handoff.yazi/assets/setup.sh"
```

同一份配置请选择一种安装方式。如果旧快捷键指向不存在的根目录脚本，请从 [assets/keymap.toml](./assets/keymap.toml) 复制对应的 `run` 行，保留自己的按键。

</details>

### 已安装的用户

**升级到 v0.3.0** 后再运行一次安装脚本，即可在 `\R` 未被占用时添加快捷上传。也可以从[模板](./assets/keymap.toml)手动复制这一项。原来的 `\r` 会直接打开新版浏览器，回车只进入目录。上传时按 `u` 检查，按 `y` 确认。

运行 `ya pkg upgrade` 更新插件，Git 安装则在插件目录运行 `git pull --ff-only`。升级会保留原来的键位。若要使用新版二级菜单，请在 `keymap.toml` 中用[模板](./assets/keymap.toml)的 `\o` 条目替换原来的 `\of`、`\ov`、`\oc`、`\oo` 等绑定。若要保留直接按键，继续使用旧绑定即可。

只预编译、不改键位时，在上面的安装命令中为 `setup.sh` 加上 `--precompile`。若自定义了 `cache_dir`，在该参数后追加同一目录的绝对路径。

## 快捷键

![按反斜杠查看快捷键](./docs/menu.png)

| 按键 | 操作 |
| --- | --- |
| `\c` | 将文件对象复制到剪贴板 |
| `\z` | 新建 ZIP 压缩包并复制 |
| `\x` | 解压一个 ZIP 到同级目录，保留已有文件 |
| `\s` | 选择隔空投送或准备粘贴到其他应用 |
| `\r` | 浏览 SSH 主机，上传或下载文件 |
| `\R` | 直接上传到预先固定的目标 |
| `\o` | 打开二级菜单，按 `f` 进入 Finder，按 `o` 搜索应用并打开所选项 |
| `\ov`、`\oc`、`\ow` | 用已安装的 VS Code、Cursor、Winc 打开目录 |

**压缩**成功后会显示选中项数量和 ZIP 大小。插件使用 macOS 自带的 `bsdtar` 创建 UTF-8 ZIP，省略 Mac 资源分支等专用元数据。选中 `reports/a.csv` 和 `reports/b.csv` 时，ZIP 顶层就是 `a.csv` 和 `b.csv`。不同子目录中的文件会保留相对层级。每个 ZIP 都放在独立的临时目录，后续压缩会清理过期 ZIP，默认保留 24 小时。

**分享**菜单会在 `/Applications`、`/Applications/Setapp`、`/System/Applications` 和 `~/Applications` 中查找配置的应用。按 `a` 将原始选中项交给隔空投送。选择标有 ⌘V 的应用，或按 `o` 选择其他应用，插件会复制文件并打开应用。请选好会话或文档后按 **⌘V**。插件不会自动发送，选中项含目录时会先将整组文件打成 ZIP。

![分享菜单中只列出检测到的应用](./docs/share.png)

**打开目录**时，先按 `\o`，再按菜单中的键。`\of` 和编辑器操作打开光标所在的目录，光标停在文件上或列表为空时打开当前目录。`\oo` 用 `fzf` 搜索应用，打开所选文件，并将上次使用的应用放在列表首位。

## 个性化配置

把个人设置放进 Yazi 的 `init.lua`，升级插件时可以保留。所有选项都可省略。`share_apps` 会替换内置应用列表，按键 `a` 留给隔空投送。给 `o` 分配应用会取代“更多应用”入口。非标准位置的应用可填 `.app` 的绝对路径。

```lua
require("handoff"):setup {
    share_apps = { m = "Mail", s = "Slack", w = "WeChat" },
    archive_cleanup_minutes = 1440,
    airdrop_timeout_seconds = 300,
}
```

可将 `archive_dir` 和 `cache_dir` 设为专用目录的绝对路径。压缩包默认保存在系统临时目录下，Swift 辅助程序和 Clang 模块默认缓存在 `~/Library/Caches/handoff.yazi`。缺少 `HOME` 时会回退到临时目录。原有 [config.lua](./config.lua) 配置仍然有效，`init.lua` 中的选项优先。

想用其他编辑器打开目录，可以在 `keymap.toml` 中添加以下条目。把 `Zed` 换成已安装的应用名称，包含空格的名称请保留引号。

```toml
[[mgr.prepend_keymap]]
on   = [ "\\", "Z" ]
run  = "plugin handoff -- open_app 'Zed'"
desc = "Open in Zed"
```

## 远程同步

1. 在 `~/.ssh/config` 中配置具体的主机别名。使用 `ssh -o BatchMode=yes my-host true` 验证免交互登录。
2. 在 Yazi 按 `\r`，输入主机别名并回车。浏览器使用 macOS 系统 Zsh 的 `zsh/curses` 模块。上传前先选好本地文件，或把光标停在要上传的项目上。
3. 看清顶部的主机和**当前目录**。按 `u` 准备上传，或按 `d` 选择要下载的文件。在确认页按 `y` 传输，按 Esc 返回浏览。

| 按键 | 远程目录浏览 |
| --- | --- |
| `j` / `k` 或 ↓ / ↑ | 移动光标，不访问网络 |
| `l`、→ 或回车 | 进入光标所在的子目录 |
| `h` 或 ← | 返回上层，光标停在刚离开的目录 |
| `-` | 在最近两个目录之间切换 |
| `g` / `G` | 跳到首项或末项 |
| `/` | 按名称筛选，回车应用，Esc 清空 |
| 空格 | 加载光标所在目录的预览，在右栏显示 |
| `r` | 刷新当前目录 |
| `f` / `F` | 收藏或取消收藏当前目录 / 查看当前主机的收藏。在收藏列表按 `x` 可移除条目 |
| `H` | 查看这台主机最近成功上传的 10 个不同目录 |
| `p` → `y` | 固定当前目录为快捷上传目标，在已固定的目录再次操作可解除 |
| `u` → `y` | 检查后上传到顶部显示的目录，按 `j` / `k` 滚动检查清单 |
| `d` | 列出远端文件。空格多选，回车检查，`y` 下载 |
| `q` | 退出浏览，返回 Yazi |

例如，顶部显示 `/srv`，光标停在 `images/` 时，按 `u` 的目标是 `/srv`。要传到 `/srv/images`，先按 `l` 进入。浏览器会在本次会话中缓存已访问的目录，退出后释放。窄窗口会自动收起父目录栏和预览栏。

**上传。** 确认页递归统计普通文件数量和未压缩大小，包含隐藏文件，不跟随符号链接。远端同名文件可能会被更新。单项上传成功后复制远端项目路径，多项上传则复制目标目录。

**快捷上传。** 按 `p` 再按 `y` 固定一个主机和目录。在 Yazi 按 `\R`（大写 R）就会**直接上传，不再二次确认**，使用选中项或光标下的项目。其他上传不会改变固定目标。主机、SSH 配置路径或目录不可用时，快捷上传会停止。固定新目标会替换原目标。

**下载。** 本地空目录也能按 `\r` 进入。用 `d` 查看远端当前目录的普通文件，`/` 筛选。没有多选时，回车选取光标所在的文件。下载到当前 Yazi 本地目录，跳过同名文件和符号链接，不改动上传历史和剪贴板。

![选择要下载的远端文件](./docs/download.png)

**历史与收藏。** 每个 SSH 别名单独记忆上次成功上传的目录。如果目录不可用，依次尝试远端家目录下与本地当前目录同名的文件夹、远端家目录。旧版记录会自动读取。历史、收藏和固定目标保存在本地 `$XDG_STATE_HOME/yazi/handoff`，默认为 `~/.local/state/yazi/handoff`。

主机列表支持一行多个 `Host` 别名、`Include` 通配符和最多八层嵌套引用。解析时会跳过注释、通配主机名和否定规则。列表不会计算 SSH 条件规则，暂不支持含控制字符的远程名称。

在启动 Yazi 前设置以下环境变量。原有 `SMART_ACTION_*` 变量仍然兼容。

| 环境变量 | 用途 |
| --- | --- |
| `HANDOFF_SSH_CONFIG_PATH` | 指定主机列表、SSH 和 rsync 使用的 SSH 配置文件 |
| `HANDOFF_HOME` | 指定查找 SSH 配置和本地状态时使用的家目录 |
| `HANDOFF_STATE_ROOT` | 指定保存最近主机、目录和应用的 `yazi/handoff/` 的父目录 |
| `HANDOFF_REMOTE_SYNC_DEBUG` | 设为 `1` 后记录主机和路径信息 |
| `HANDOFF_REMOTE_SYNC_DEBUG_LOG` | 指定日志路径，默认在系统临时目录下的 `handoff-remote-sync-debug.log` |

## 参与开发

在 macOS 上准备 Python 3.11+、Lua、Git 和 Yazi，运行 `python3 -B -m unittest discover -s tests -v`。测试使用临时配置和本地模拟的 SSH 连接。需要手动验证的项目见[发布检查清单](./RELEASE_CHECKLIST.md)。

[MIT 许可证](./LICENSE)
