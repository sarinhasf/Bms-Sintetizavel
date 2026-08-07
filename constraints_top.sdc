####################################################################
## Clock
####################################################################

create_clock -name sys_clk -period 10 -waveform {0 5} [get_ports "sys_clk"]
set_clock_transition -rise 0.1 [get_clocks "sys_clk"]
set_clock_transition -fall 0.1 [get_clocks "sys_clk"]
set_clock_uncertainty 0.01 [get_ports "sys_clk"]

####################################################################
## Input delays
####################################################################

set_input_delay -max 1.0 [get_ports "sys_rst"]    -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "CHG_PWR_GD"] -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "I_DIR"]      -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "V1_dig"]     -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "V2_dig"]     -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "V3_dig"]     -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "V4_dig"]     -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "I_dig"]      -clock [get_clocks "sys_clk"]
set_input_delay -max 1.0 [get_ports "T_dig"]      -clock [get_clocks "sys_clk"]

####################################################################
## Output delays
####################################################################

set_output_delay -max 1.0 [get_ports "CHG_EN"]       -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "DSCHG_EN"]     -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "OV_FLG"]       -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "UV_FLG"]       -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "OT_FLG"]       -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "LK_FLG"]       -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "BAL_FLG"]      -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "bal_cmd_out"]  -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "SOC_DATA_OUT"] -clock [get_clocks "sys_clk"]
set_output_delay -max 1.0 [get_ports "Estado_atual"] -clock [get_clocks "sys_clk"]

####################################################################
## Barramento I2C - assincrono ao sys_clk
##
## I2C_SCL e I2C_SDA sao gerados por um mestre externo, com clock
## proprio. Nao existe relacao de fase com o sys_clk, entao esses
## caminhos nao podem ser temporizados.
##
## ATENCAO: as linhas abaixo apenas informam a ferramenta de que nao
## ha relacao de fase. ELAS NAO CORRIGEM O PROBLEMA DE CDC - o RTL
## ainda amostra SCL e SDA sem sincronizador de 2 flip-flops, o que e
## um risco real de metaestabilidade em silicio. Enquanto isso nao
## for corrigido no RTL, trate o timing do I2C como nao verificado.
####################################################################

set_false_path -from [get_ports "I2C_SCL"]
set_false_path -from [get_ports "I2C_SDA"]
set_false_path -to   [get_ports "I2C_SDA"]
