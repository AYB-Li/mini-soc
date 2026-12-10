# mini-soc

基于 Artix-7（xc7a75tcsg324-1）的最小片上系统：单条 APB 总线挂 UART / SPI / I2C 三个外设，每个模块都带自验证 testbench，一条命令跑完全部回归。

## 系统框图

```
                 ┌───────────────┐
  APB 主机 ─────►│  apb_decoder  │  按 paddr[11:8] 分发 psel
 (v1 由 tb 扮演)  └──┬─────┬─────┬┘
                    │     │     │
          0x0xx ────┘     │     └──── 0x2xx
                    │     │
                    ▼     ▼            ▼
              ┌─────────┐ ┌─────────┐ ┌─────────┐
              │uart_apb │ │spi_apb  │ │i2c_apb  │   寄存器层
              ├─────────┤ ├─────────┤ ├─────────┤
              │  UART   │ │spi_master│ │i2c_master│  协议核心
              └────┬────┘ └────┬────┘ └────┬────┘
                   │           │           │
                 tx/rx   sclk/cs_n/    scl/sda
                         mosi/miso    (三态，外部上拉)
```

## 地址空间

| 段 (paddr[11:8]) | 外设 | 基址 | 寄存器偏移 |
|---|---|---|---|
| 0x0 | UART | 0x000 | STATUS 0x04 / TXDATA 0x08 / RXDATA 0x0C / BAUD 0x10 |
| 0x1 | SPI | 0x100 | STATUS 0x04 / TXDATA 0x08 / RXDATA 0x0C / DIV 0x10 |
| 0x2 | I2C | 0x200 | STATUS 0x04 / CTRL 0x08 / TXDATA 0x0C / RXDATA 0x10 / DIV 0x14 |
| 其他 | 空洞 | — | 读返回 0，不选中任何从机 |

寄存器位域和访问约定见 [docs/architecture.md](docs/architecture.md)。

## 模块清单与验证状态

| 模块 | 关键特性 | tb | 状态 |
|---|---|---|---|
| `rtl/common/FIFO` | 同步 FIFO，uart_apb 接收队列 | tb_FIFO | ✅ 已验证 |
| `rtl/common/async_fifo` | 格雷码跨时钟域 FIFO，异频读写 | tb_async_fifo（276 次传输） | ✅ 已验证 |
| `rtl/peripherals/uart/uart_regs` | UART 的 APB 寄存器块，标志读清延后一拍 | tb_uart_regs（11 组） | ✅ 已验证 |
| `rtl/peripherals/uart/UART_tx` `UART_RX` `UART` | 8N1，RX 16 倍过采样，帧错误检测 | tb_UART（256 字节回环） | ✅ 已验证 |
| `rtl/peripherals/uart/uart_apb` | 寄存器 + UART + FIFO 完整外设 | tb_uart_apb（9 组，264 字节） | ✅ 已验证 |
| `rtl/peripherals/spi/spi_master` | Mode 0，MSB 先出，分频可配 | tb_spi_master（6 组，263 帧） | ✅ 已验证 |
| `rtl/peripherals/spi/spi_slave` | 三级同步，MISO 高阻 | tb_spi_slave（5 组，262 帧） | ✅ 已验证 |
| `rtl/peripherals/spi/spi_regs` | SPI 寄存器接口 | tb_spi_regs（6 组） | ✅ 已验证 |
| `rtl/peripherals/spi/spi_apb` | 寄存器 + 主机封装 | 随 tb_mini_soc 验证 | ✅ 已验证 |
| `rtl/peripherals/i2c/i2c_master` `i2c_slave` | 7 位地址，NACK 检测，主机侧拉伸超时 | tb_i2c_link（514 帧 + nack + stretch） | ✅ 已验证 |
| `rtl/peripherals/i2c/i2c_regs` | I2C 寄存器接口，CTRL 锁存地址/方向 | tb_i2c_regs（7 组） | ✅ 已验证 |
| `rtl/peripherals/i2c/i2c_apb` | 寄存器 + 主机封装 | 随 tb_mini_soc 验证 | ✅ 已验证 |
| `rtl/soc/apb_decoder` | psel 互斥分发，prdata/pready 回收 | tb_apb_decoder（6 组，4096 地址遍历） | ✅ 已验证 |
| `rtl/soc/miniSoc` | SoC 顶层，I2C 开漏落三态 | tb_mini_soc（6 组） | ✅ 已验证 |

已知限制（v1）：

- SPI / I2C 的 DIV 寄存器只存值，未接到协议核心，实际分频固定（SPI `DIV=4`，I2C `DIV=500`）
- I2C 从机不做时钟拉伸（`scl_oe` 恒 0），只有主机侧检测拉伸并超时
- UART 接收分频为 `div_bit/16`，BAUD 必须是 16 的整数倍
- 尚无 CPU，APB 主机由 testbench 扮演

## 如何跑仿真

```bash
# 需要 Vivado 2026.1（xsim），在仓库根目录执行
vivado -mode batch -source sim/run_all.tcl
```

脚本依次编译并运行全部 12 个 testbench，逐个打印 `ALL PASSED` / `FAILED`，最后给出汇总表；日志在 `sim/out/<top>/`。波形截图在 [docs/waveforms](docs/waveforms)。

## 目录结构

```
mini-soc/
├── README.md
├── docs/
│   ├── architecture.md     地址空间、寄存器位域、层次约定
│   └── waveforms/          各模块仿真波形截图
├── rtl/
│   ├── common/             基础件：FIFO、async_fifo
│   ├── peripherals/        uart / spi / i2c（协议核心 + 寄存器 + 封装）
│   └── soc/                apb_decoder、miniSoc
├── tb/                     与 rtl 镜像对应的 testbench
└── sim/run_all.tcl         一条命令跑全部回归
```
