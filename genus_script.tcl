###############################################################
## Library setup
##
## Mesma biblioteca usada no LAB5. O caminho abaixo assume que a
## pasta LIB/ do laboratorio continua em:
##     CI DIGITAL - CEPEDI/lab5/LIB/
## e que este script e rodado de dentro da pasta do projeto:
##     CI DIGITAL - CEPEDI/projeto-final-sintetizavel/
## Se a LIB estiver em outro lugar, ajuste so a linha seguinte.
###############################################################

set_db init_lib_search_path ../lab5/LIB/
set_db init_hdl_search_path ./
read_libs slow_vdd1v0_basicCells.lib

####################################################################
## Load Design
##
## Somente os 12 arquivos SINTETIZAVEIS. Ficam de fora, por conterem
## initial / $readmemh / integer / atrasos #:
##     tb_bms_reativo.v      (testbench)
##     bms_battery_model.v   (modelo comportamental da bateria)
##     bms_battery_rom.v     (ROM do dataset NASA, nao instanciada)
####################################################################

read_hdl {
    bms_regs_entrada.v
    bms_rom.v
    i2c_slave_controller.v
    bms_mux_A.v
    bms_mux_B.v
    bms_ula.v
    bms_reg_status.v
    bms_soc_coulomb.v
    bms_control_potencia.v
    bms_control_balanceamento.v
    bms_FSM.v
    top_bms.v
}

elaborate bms_top
check_design -unresolved

## Opcional: faz a sintese PARAR se algum latch for inferido, em vez
## de virar um warning perdido no log. Descomente para ativar.
# set_db hdl_error_on_latch true

####################################################################
## Constraints Setup
####################################################################

read_sdc ./constraints_top.sdc

####################################################################################################
## Synthesis Effort
####################################################################################################

set_db syn_generic_effort medium
set_db syn_map_effort medium
set_db syn_opt_effort medium

####################################################################################################
## Synthesizing to generic
####################################################################################################

syn_generic

####################################################################################################
## Synthesizing to gates
####################################################################################################

syn_map

#######################################################################################################
## Optimize Netlist
#######################################################################################################

syn_opt

#################################
### Reports
#################################

## No LAB5 as pastas ja existiam no repositorio; aqui elas sao criadas
## na hora para o script rodar numa arvore limpa.
file mkdir reports
file mkdir outputs

report_timing > reports/report_timing.rpt
report_power  > reports/report_power.rpt
report_area   > reports/report_area.rpt
report_qor    > reports/report_qor.rpt

#################################
### Outputs
#################################
write_db bms_top -to_file design.db
write_hdl > outputs/bms_top_netlist.v
write_sdc > outputs/bms_top_sdc.sdc
write_sdf -timescale ns -nonegchecks -recrem split -edges check_edge  -setuphold split > outputs/delays.sdf
