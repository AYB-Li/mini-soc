# mini-soc 全量回归
#
# 用法（仓库根目录，需 Vivado 2026.1 的 xvlog/xelab/xsim 在 PATH 中）：
#   vivado -mode batch -source sim/run_all.tcl
#
# 每个 testbench 单独编译运行，日志写到 sim/out/<top>/，
# 汇总表打印在终端，脚本以 0（全部 PASS）/ 1（有 FAIL）退出。

set ROOT [file normalize [file join [file dirname [info script]] ..]]
set OUT  [file join $ROOT sim out]
file mkdir $OUT

# ---------- 源码分组 ----------
set SRC_UART_REGS {rtl/peripherals/uart/uart_regs.v}
set SRC_FIFO     {rtl/common/FIFO.v}
set SRC_ASYNC_FIFO {rtl/common/async_fifo.v}
set SRC_UART     {rtl/peripherals/uart/UART.v rtl/peripherals/uart/UART_tx.v rtl/peripherals/uart/UART_RX.v}
set SRC_UART_APB {rtl/peripherals/uart/uart_apb.v}
set SRC_SPI_M    {rtl/peripherals/spi/spi_master.v}
set SRC_SPI_S    {rtl/peripherals/spi/spi_slave.v}
set SRC_SPI_REGS {rtl/peripherals/spi/spi_regs.v}
set SRC_SPI_APB  {rtl/peripherals/spi/spi_apb.v}
set SRC_I2C_M    {rtl/peripherals/i2c/i2c_master.v}
set SRC_I2C_S    {rtl/peripherals/i2c/i2c_slave.v}
set SRC_I2C_REGS {rtl/peripherals/i2c/i2c_regs.v}
set SRC_I2C_APB  {rtl/peripherals/i2c/i2c_apb.v}
set SRC_DECODER  {rtl/soc/apb_decoder.v}
set SRC_SOC      {rtl/soc/miniSoc.v}

# ---------- 回归列表：{top 顶层名} {tb 文件} {依赖源码...} ----------
# 注意：源码分组用 concat 摊平成一维列表，lassign 只会把第 3 个元素给 srcs
set TESTS [list \
    [list tb_FIFO        tb/common/tb_FIFO.v \
        [concat $SRC_FIFO]] \
    [list tb_async_fifo  tb/common/tb_async_fifo.sv \
        [concat $SRC_ASYNC_FIFO]] \
    [list tb_uart_regs   tb/peripherals/uart/tb_uart_regs.v \
        [concat $SRC_UART_REGS]] \
    [list tb_UART        tb/peripherals/uart/tb_UART.v \
        [concat $SRC_UART]] \
    [list tb_uart_apb    tb/peripherals/uart/tb_uart_apb.v \
        [concat $SRC_UART $SRC_UART_APB $SRC_UART_REGS $SRC_FIFO]] \
    [list tb_spi_master  tb/peripherals/spi/tb_spi_master.v \
        [concat $SRC_SPI_M]] \
    [list tb_spi_slave   tb/peripherals/spi/tb_spi_slave.v \
        [concat $SRC_SPI_S]] \
    [list tb_spi_regs    tb/peripherals/spi/tb_spi_regs.v \
        [concat $SRC_SPI_REGS]] \
    [list tb_i2c_link    tb/peripherals/i2c/tb_i2c_link.v \
        [concat $SRC_I2C_M $SRC_I2C_S]] \
    [list tb_i2c_regs    tb/peripherals/i2c/tb_i2c_regs.v \
        [concat $SRC_I2C_REGS]] \
    [list tb_apb_decoder tb/soc/tb_decoder.v \
        [concat $SRC_DECODER]] \
    [list tb_mini_soc    tb/soc/tb_minisoc.v \
        [concat $SRC_SOC $SRC_DECODER \
                $SRC_UART $SRC_UART_APB $SRC_UART_REGS $SRC_FIFO \
                $SRC_SPI_M $SRC_SPI_S $SRC_SPI_REGS $SRC_SPI_APB \
                $SRC_I2C_M $SRC_I2C_S $SRC_I2C_REGS $SRC_I2C_APB]] \
]

# ---------- 单个 testbench：编译 → 展开 → 运行 ----------
proc run_one {top tb rel_srcs} {
    global ROOT OUT
    set work [file join $OUT $top]
    file delete -force $work
    file mkdir $work

    set files {}
    foreach f $rel_srcs { lappend files [file join $ROOT $f] }
    set tb_file [file join $ROOT $tb]

    set cwd [pwd]
    cd $work
    set status FAIL
    # RTL 按 Verilog 编译，testbench 用到 logic/int/++ 等语法，按 SystemVerilog 编译
    if {[catch {exec xvlog -log [file join $work xvlog.log] {*}$files} err]} {
        puts "  xvlog(rtl) 失败: $err"
    } elseif {[catch {exec xvlog -sv -log [file join $work xvlog_tb.log] $tb_file} err]} {
        puts "  xvlog(tb) 失败: $err"
    } elseif {[catch {exec xelab -debug off -top $top -snapshot $top \
                        -timescale 1ns/1ps -log [file join $work xelab.log]} err]} {
        puts "  xelab 失败: $err"
    } elseif {[catch {exec xsim $top -runall -log [file join $work xsim.log]} sim_out]} {
        puts "  xsim 失败: $sim_out"
    } else {
        foreach line [split $sim_out "\n"] {
            if {[string match "*ALL PASSED*" $line]} { set status PASS }
            if {[string match "*FAILED*" $line] || [string match "TIMEOUT" $line]} {
                puts "  $line"
            }
        }
    }
    cd $cwd
    return $status
}

# ---------- 跑全部 ----------
set pass 0
set fail 0
set results {}
foreach t $TESTS {
    lassign $t top tb srcs
    puts "==== $top ===="
    set st [run_one $top $tb $srcs]
    puts "  -> $st"
    lappend results [list $top $st]
    if {$st eq "PASS"} { incr pass } else { incr fail }
}

puts ""
puts "================ 回归汇总 ================"
foreach r $results { lassign $r top st; puts [format "  %-16s %s" $top $st] }
puts "  PASS: $pass    FAIL: $fail"
puts "=========================================="

if {$fail > 0} { exit 1 }
exit 0
