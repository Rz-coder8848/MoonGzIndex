# MoonGzIndex 终验 Demo

从 [v0.11.1 发布页](https://github.com/Rz-coder8848/MoonGzIndex/releases/tag/v0.11.1) 下载 ZIP。解压后进入对应目录，用 Python 3.8 或更新版本运行。临时目录须可写，Node.js 和 POSIX 原生版还需要硬链接支持。

| 安装包 | 命令 |
| --- | --- |
| Windows x64 原生版 | `python demo.py --native ./gzindex.exe` |
| Linux x64 原生版 | `python3 demo.py --native ./gzindex` |
| Node.js 24 版 | `python demo.py --cli gzindex.js` |

每个 ZIP 都有配套的 SHA-256 文件。Windows 用 `Get-FileHash -Algorithm SHA256 <zip>` 核对摘要。Linux 在 ZIP 所在目录运行 `sha256sum -c <zip>.sha256`。若 Linux 解压工具未保留执行权限，先运行 `chmod +x gzindex gzindex_probe`。

样本在临时目录中离线生成。成功时退出码为 0，最后一行是 `RESULT: PASS`。断言失败时报告场景并返回非零退出码。CI 将三个解压包运行后的标准输出与[完整预期输出](../tools/demo.expected.txt)逐字节比较。

| 场景 | 核对内容 |
| --- | --- |
| 单成员压缩日志 | 建索引后启动新进程强制复用索引。对照 Python gzip 取出 31 字节告警，并校验整个 gzip 成员 |
| 从检查点恢复 | 从解压后偏移 820000 读取 500 字节。样本在查询阶段向底层回调请求 65536 字节，所有读取都从压缩偏移 700000 之后开始 |
| 二进制归档导出 | 由 Python tar 元数据定位负载。用外置索引导出 64 字节，并与 Python tar 的读出结果逐字节比较 |
| 异常与恢复 | 检查缺失、损坏和过期索引，重建并重试。验证越界、拒绝覆盖、扫描上限保护旧索引以及 CRC 校验失败 |

探针在加载索引之后记录定位读取回调，请求字节数包含预读。建索引和加载时的源指纹采样发生在统计之前。完整校验命令 `verify` 会扫描 gzip 并检查各成员尾部。[检查点设计说明](design.md)

## 源码和 Mooncakes 复现

在仓库根目录用 MoonBit、Node.js 24 和 Python 3.8 或更新版本运行 `python tools/demo.py`。库示例可单独运行 `moon run --target wasm-gc examples/batch`。

如需验证正式发布的包，先在独立目录用 `moon new gzindex_consumer` 创建项目，再进入项目执行 `moon add Rz-coder8848/moon_gzindex@0.11.1`。将[示例代码](../examples/batch/main.mbt)和[包配置](../examples/batch/moon.pkg)复制到新项目的 `batch` 子目录，运行 `moon run --target wasm-gc batch`。示例会核对三个区间的内容及请求顺序，并校验跨成员流式读取的 48 字节。首次安装依赖需要访问 Mooncakes。
