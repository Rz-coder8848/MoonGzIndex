# MoonGzIndex 中文快速上手

MoonGzIndex 为现有 gzip 文件建立可复用的 DEFLATE 检查点索引。输入解压后的字节偏移和长度，程序从最近的检查点恢复解压并读取目标区间。单成员和拼接成员都受支持，原 gzip 文件保持原样。

支持成员间和文件末尾的零填充。完整校验要求文件从有效 gzip 成员开始，并逐个检查成员尾部。

[English README](README.md) · [下载 CLI](https://github.com/Rz-coder8848/MoonGzIndex/releases/latest) · [Mooncakes 包](https://mooncakes.io/docs/Rz-coder8848/moon_gzindex)

Windows 和 Linux CI 均使用 `moonc 1.0.0-rc3` 完成了 v0.11.1 的构建和测试。[查看构建与测试日志](https://github.com/Rz-coder8848/MoonGzIndex/actions/runs/51916714038)

## 直接运行

发布页提供 Windows x64 与 Linux x64 原生 ZIP。解压后，在 Windows 上运行 `./gzindex.exe --help`，在 Linux 上运行 `./gzindex --help`。将下文的 `node gzindex.js` 换成对应的原生可执行文件，即可使用相同的命令和 MGZI 索引。

原生 ZIP 内的演示可用 `python demo.py --native ./gzindex` 运行，Windows 将文件名改为 `./gzindex.exe`。

从发布页下载并解压 CLI ZIP，使用 Node.js 24 运行。以下命令以本地已有的 sample.gz 为例。

~~~sh
node gzindex.js build sample.gz
node gzindex.js info sample.gz --json
node gzindex.js read sample.gz 1024 64 --require-index -o slice.bin
node gzindex.js verify sample.gz
~~~

- build 默认生成 sample.gz.mgzi。源目录只读时，给四个命令都传入同一个 --index PATH，把索引放在另一个可写目录。
- 默认从 1 MiB 目标间距开始，达到 64 MiB 索引预算时自动抽稀检查点。显式指定间距遇到容量错误时，去掉间距参数重新建索引。可用 `info --json` 查看实际最大跨度。
- read 的偏移从零开始，单位是解压后的字节。起点在 EOF 时返回空结果，区间超出 EOF 时返回剩余字节，起点超出 EOF 时报告错误。
- -o 创建新文件，保留已有文件。使用 -o 或 --index 创建新文件时，Node.js 和 POSIX 原生版要求目标文件系统支持硬链接，Windows 原生版使用 MoveFileExW。
- build 和 verify 支持 --max-output 限制累计解压字节。read 和 info 也可用该选项限制临时建索引，或用 --require-index 要求已有索引。

### 读取前校验索引

默认加载索引时只采样压缩文件的头、中、尾各至多 4 KiB。采样区外的变化可能导致旧索引静默返回过期字节。源文件更新后请重建索引，读取期间保持源文件稳定并使用可信索引。

~~~sh
node gzindex.js read sample.gz 1024 64 --require-index --verify-on-load --max-output 1073741824 -o checked.bin
node gzindex.js info sample.gz --verify-on-load --json
~~~

从 0.11.1 起，read 和 info 加上 --verify-on-load 会先完整扫描各成员，校验尾部和全部已保存的检查点，再输出结果。每次查询都要承担全量扫描开销，--max-output 限制扫描时的累计解压字节。缺少索引时，临时建索引已经完成全流校验。加 --require-index 可要求索引必须存在。保留所有检查点状态的合法变更仍可能通过校验。

## 一键终验 Demo

| 场景 | 示例验证 |
| --- | --- |
| 历史日志排查 | 生成单成员日志归档，重新打开索引，从已知原文偏移提取指定告警 |
| 从检查点恢复 | 从解压后偏移 820000 读取 500 字节，核对返回内容并确认查询跳过了压缩文件前缀 |
| 二进制归档导出 | 用 tar 元数据定位文件内容，通过外置索引导出指定的 64 字节 |
| 异常与恢复 | 重建缺失、损坏或过期的索引并重试，检查越界、拒绝覆盖、扫描上限和 CRC 错误 |

从[终验 Demo 发布页](https://github.com/Rz-coder8848/MoonGzIndex/releases/tag/v0.11.1)下载并解压 Windows 或 Linux 原生 ZIP。Windows 运行 `python demo.py --native ./gzindex.exe`，Linux 运行 `python3 demo.py --native ./gzindex`。原生演示需要 Python 3.8 或更新版本，样本在本地生成，正常运行的最后一行为 `RESULT: PASS`。

在仓库根目录使用 MoonBit、Node.js 24 和 Python 3.8 或更新版本运行同一演示。

~~~sh
python tools/demo.py
~~~

另有独立的[数据集抽样示例](examples/batch/main.mbt)。它按请求顺序核对三个乱序、部分重叠的区间，并校验跨 gzip 成员流式读取的 48 字节。

~~~sh
moon run --target wasm-gc examples/batch
~~~

详见[验收指南](docs/demo.zh-CN.md)和[完整预期输出](tools/demo.expected.txt)。

## 在 MoonBit 项目中使用

~~~sh
moon add Rz-coder8848/moon_gzindex@0.11.1
~~~

在调用方的 `moon.pkg` 中添加导入。

~~~moonbit
import {
  "Rz-coder8848/moon_gzindex" @gzindex,
}
~~~

例如，以下函数保存并重新加载索引，再读取开头的 64 字节。

~~~moonbit
fn preview(compressed : Bytes) -> Bytes raise {
  let index = @gzindex.build_index(compressed)
  let reopened = @gzindex.load_index(index.to_sidecar(), compressed)
  reopened.read_range(0L, 64)
}
~~~

- 对字节缓冲区使用 build_index 和 load_index。对大文件使用 build_index_from 和 load_index_from，传入精确的定位读取回调，并在使用索引期间保持文件不变。
- read_range 返回单段字节，read_ranges 合并重叠或相邻区间并保留调用顺序。大区间可用 read_range_to，每次最多交付 64 KiB。
- stats 报告索引大小和最大检查点跨度。verify 逐项核对已保存的检查点，并验证各成员尾部。

## 工程边界与复现证据

CLI 提供 Windows x64、Linux x64 原生程序和 Node.js 24 版本。检查点只能落在 DEFLATE 块边界，实际间隔可能超过目标间隔。加载索引使用采样指纹检查常见误配。修改源文件后应重建索引，完整校验会扫描原文件。

[设计与技术参考](docs/design.md) · [MGZI 索引格式](docs/index-format.md) · [万级区间测试和性能复现](docs/verification.md)
