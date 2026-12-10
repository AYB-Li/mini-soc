# 架构说明

## 层次划分

```
soc/        miniSoc        SoC 顶层：译码器 + 三个外设，I2C 开漏落三态
            apb_decoder    APB 地址译码、prdata/pready 回收
peripherals/
  uart/     uart_apb       寄存器层 + 协议核心 + FIFO 的完整外设
            UART           UART_tx + UART_RX 收发核心
  spi/      spi_apb        spi_regs + spi_master
            spi_regs       APB 寄存器接口
            spi_master     SPI 主机（另带 spi_slave 供 tb 作响应方）
  i2c/      i2c_apb        i2c_regs + i2c_master
            i2c_regs       APB 寄存器接口
            i2c_master     I2C 主机（另带 i2c_slave 供 tb 作响应方）
common/     apb_regs       UART 用的 APB 寄存器块
            FIFO           同步 FIFO（uart_apb 接收队列）
            async_fifo     格雷码跨时钟域 FIFO（暂未接入 SoC）
```

所有模块共用同一个 `clk` 和低有效异步复位 `rst_n`。

## APB 访问约定

- 三个寄存器块都满足 `pready = 1`，零等待
- 读写命中条件：`access = psel && penable`（即 APB 的 ACCESS 相位），`wr_hit = access && pwrite`，`rd_hit = access && !pwrite`
- 触发型写寄存器（TXDATA）只产生**单拍**脉冲；busy 期间写入被丢弃并置 `ovf_flag`
- 状态标志采用「置位优先、读清延后一拍」：读 STATUS 的下一拍才清标志，保证 ACCESS 期间 `prdata` 稳定

## 地址译码（apb_decoder）

| 功能 | 实现 |
|---|---|
| psel 分发 | `psel_uart/spi/i2c = psel && (paddr[11:8] == 0/1/2)`，同一时刻至多一家 |
| prdata 回收 | 按 `paddr[11:8]` 多路选择，未命中返回 0 |
| pready 回收 | 按段选择对应从机的 `pready`；`psel=0` 或空洞地址给 1 |
| 低 8 位 | 直接广播给从机，段内偏移由各寄存器块自己解析 |

## 寄存器位域

### UART（基址 0x000，apb_regs）

| 偏移 | 名称 | 读写 | 位域 |
|---|---|---|---|
| 0x04 | STATUS | R | [3] ovf_flag，[2] err_flag（帧错误），[1] 接收队列非空，[0] tx_busy |
| 0x08 | TXDATA | W | [7:0] 发送数据，写入触发一次发送 |
| 0x0C | RXDATA | R | [7:0] 接收队列数据（空时读 0，非空时产生 `rd_en` 弹出） |
| 0x10 | BAUD | R/W | 分频值 `baud_value`，复位默认 160 |

`ovf_flag` 置位条件：接收队列满时又收到好帧，或 tx_busy 期间写 TXDATA。

### SPI（基址 0x100，spi_regs）

| 偏移 | 名称 | 读写 | 位域 |
|---|---|---|---|
| 0x04 | STATUS | R | [2] ovf_flag，[1] rx_valid，[0] busy |
| 0x08 | TXDATA | W | [7:0] 发送数据，写入触发一帧 |
| 0x0C | RXDATA | R | [7:0] 接收数据，读后清 rx_valid |
| 0x10 | DIV | R/W | 分频值，复位默认 4 |

### I2C（基址 0x200，i2c_regs）

| 偏移 | 名称 | 读写 | 位域 |
|---|---|---|---|
| 0x04 | STATUS | R | [3] ovf_flag，[2] ack_err，[1] rx_valid，[0] busy |
| 0x08 | CTRL | R/W | [7:1] 从机地址，[0] 读写方向（0=写，1=读）；只存不触发 |
| 0x0C | TXDATA | W | [7:0] 数据；写入时锁存 CTRL 并触发一帧 |
| 0x10 | RXDATA | R | [7:0] 接收数据（写事务为回声），读后清 rx_valid |
| 0x14 | DIV | R/W | 分频值，复位默认 500 |

I2C 事务流程：写 CTRL → 写 TXDATA → 等 busy 归零 → 读事务读 RXDATA；任何事务都应检查 STATUS.ack_err。

## 协议核心要点

**UART（8N1）**

- 发送：IDLE → START → DATA（LSB 先出）→ STOP 状态机，`tx_busy` 覆盖整帧
- 接收：两级同步后按 `div_bit/16` 产生采样节拍，16 倍过采样定位位中点；停止位为 0 判帧错误并进入 RESTART 重新同步
- 约束：BAUD 必须是 16 的整数倍

**SPI（Mode 0，MSB 先出）**

- 主机：S_IDLE → S_LEAD（建立时间）→ S_WORK（分频翻转 SCLK）→ S_TRAIL（尾部间隔）；上升沿采 MISO，下降沿换 MOSI
- 从机：sclk/cs_n/mosi 三级同步 + 沿检测；CS 无效时 MISO 高阻，CS 下降沿装载 tx_data

**I2C（7 位地址，开漏）**

- 主机：位引擎按四相位推进（Q0 换数据、Q2 在 SCL 高电平中点采样），SCL 释放后进入等待以支持时钟拉伸，超时 `DIV*100` 判错并强制收尾；事务序列 START → 地址 → 数据 → STOP
- 从机：三级同步，START/STOP 最高优先级打断；地址匹配后拉低 SDA 应答；v1 不做时钟拉伸
- SoC 顶层把 `scl_oe/sda_oe` 落成三态（`oe ? 1'b0 : 1'bz`）并回读总线电平，外部需接上拉

## 已知限制（v1）

1. SPI / I2C 的 DIV 寄存器未接到协议核心，实际分频固定为 SPI `DIV=4`、I2C `DIV=500`
2. I2C 从机不拉伸时钟；主机侧可检测拉伸并超时
3. UART BAUD 必须是 16 的整数倍
4. uart_apb 的接收队列固定为 16×8，溢出只记标志不丢数据保护
5. `async_fifo` 尚未接入 SoC，也没有 testbench
6. 无 CPU，APB 主机由 testbench 扮演
