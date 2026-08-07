# Mudanças para tornar o projeto sintetizável (Genus)

Escopo: **somente sintetizabilidade**. Bugs funcionais, testbench e recuperação de
falha ficaram de fora, conforme combinado.

---

## Arquivos alterados

### 1. `bms_control_balanceamento.v` — latch removido

O bloco combinacional que calcula `bal_cmd_calc` estava envolvido num
`if (v_min > 1'b0)` **sem `else`**. Num `always @(*)`, atribuição incompleta obriga a
síntese a inferir um **latch transparente** — inaceitável num fluxo ASIC.

O guard também não tinha função: os registradores de saída (`BAL_EN_x`) só são
atualizados quando `verifica_bal_flg = 1`, e com `v_min = 0` nenhuma célula passaria
do limiar de qualquer jeito. As quatro atribuições passaram a ser incondicionais.

Aproveitei para calcular o limiar em 11 bits (`v_min + BAL_DELTA`), que antes podia
estourar 10 bits se `v_min` passasse de 1013.

### 2. `bms_soc_coulomb.v` — divisor combinacional → divisor sequencial

Era o bloqueador principal:

```verilog
delta_soc = (I_reg * SAMPLE_TIME * SOC_FULL_SCALE) / capacidade_nom;
```

Como `capacidade_nom` é configurável por I2C em tempo de execução, isso inferia um
divisor combinacional de 32 bits num único caminho lógico.

Reescrito como **divisor sequencial (restoring), 10 iterações, uma por ciclo**:

1. **Numerador sem multiplicador.** `K_CONST = SAMPLE_TIME * SOC_FULL_SCALE` virou
   constante de elaboração, então `I_reg * K_CONST` é multiplicação por constante —
   a síntese resolve em shift-add.
2. **Pré-teste de saturação.** Se `numerador >= capacidade_nom * 2^10`, o quociente
   não caberia em 10 bits e o resultado satura em 1023 sem dividir. O teste é só um
   deslocamento e um comparador. Como o SOC satura em `SOC_FULL_SCALE` de qualquer
   forma, nenhuma informação é perdida.
3. **10 iterações bastam.** Garantido que o quociente cabe em 10 bits, os 10 bits
   altos do numerador são necessariamente menores que o divisor e servem
   diretamente como resto inicial.

**Latência:** 11 ciclos entre `sample_tick` e a atualização do SOC. A varredura
completa da FSM leva 12 ciclos (1 READ + 4 OV + 4 UV + 1 OT + 1 LK + 1 CALC), então
a conta sempre termina antes do próximo tick. O sinal `div_busy` protege o caso de
alguém encurtar a FSM no futuro: um tick que chegue com o divisor ocupado é
ignorado em vez de corromper o resultado.

`$clog2` foi substituído por uma **função constante `clogb2`**, para o módulo
continuar sendo Verilog-2001 puro e o Genus poder lê-lo com
`read_hdl -language v2001`.

> **Nota:** o underflow que eu tinha apontado no relatório de revisão (item 2.1)
> desapareceu como consequência desta reescrita, não como correção deliberada. O
> `delta_soc` agora é de 10 bits saturado, então a comparação e a subtração ficaram
> naturalmente na mesma largura — não havia como reimplementar o cálculo mantendo o
> bug.

### 3. `i2c_slave_controller.v` + `top_bms.v` — tri-state movido para o topo

O escravo I2C declarava `inout wire i2c_sda` e fazia `assign i2c_sda = oe ? 1'b0 : 1'bz;`
**no meio da hierarquia**. Num fluxo ASIC isso força a ferramenta a propagar `z` por
dentro do bloco, impede otimização e complica a inserção de pads.

Agora o escravo expõe só sinais unidirecionais (`i2c_sda_in`, `i2c_sda_oe`) e o
**único** buffer tri-state do projeto ficou em `top_bms.v`, na fronteira do chip.

A porta `inout wire I2C_SDA` do `bms_top` **não mudou** — o testbench não precisou
de nenhuma alteração.

---

## Arquivos novos

Ambos seguem a mesma base dos arquivos do LAB5 (`E1/genus_script.tcl` e
`constraints/lab5/constraints_top.sdc`), só adaptados para este projeto — mesmas
seções, mesma ordem, mesmo estilo de comandos.

| Arquivo | Para que serve |
|---|---|
| `genus_script.tcl` | Script de síntese. Mesma estrutura do LAB5: library setup → load design → constraints → efforts → `syn_generic` / `syn_map` / `syn_opt` → reports → outputs. |
| `constraints_top.sdc` | Constraints no mesmo formato do SDC do LAB5 (`create_clock` + `set_clock_transition` rise/fall + `set_clock_uncertainty` + `set_input_delay`/`set_output_delay -max 1.0`). |

### Diferenças em relação ao LAB5 (e o porquê)

| LAB5 | Aqui |
|---|---|
| `read_hdl mac.v` | `read_hdl { ... }` com os 12 arquivos sintetizáveis. O testbench, o `bms_battery_model.v` e o `bms_battery_rom.v` ficam de fora. |
| `elaborate` | `elaborate bms_top` — o projeto tem 12 módulos, é preciso dizer qual é o topo. |
| `init_hdl_search_path ../../RTL/` | `./` — os `.v` continuam na própria pasta do projeto. |
| `init_lib_search_path ../../LIB/` | `../lab5/LIB/` — reaproveita a `slow_vdd1v0_basicCells.lib` do laboratório. **Ajuste esta linha se a LIB estiver em outro lugar.** |
| `read_sdc ../../constraints/lab5/...` | `./constraints_top.sdc` |
| pastas `reports/` e `outputs/` já existiam | o script faz `file mkdir` antes de gerar os relatórios |
| clock `clk`, reset `rst`, saída `count` | portas reais do `bms_top` (`sys_clk`, `sys_rst`, e as 10 saídas) |
| — | bloco de `set_false_path` para `I2C_SCL` / `I2C_SDA`, que são assíncronos ao `sys_clk` |

O clock foi mantido em **10 ns (100 MHz)**, o mesmo período do testbench e o mesmo
usado no experimento E6 do LAB5.

Conferi porta a porta: todas as portas do `bms_top` aparecem no SDC, e o SDC não cita
nenhum nome que não exista no RTL.

---

## Verificação

| Checagem | Resultado |
|---|---|
| Lint Icarus (`-Wall`, 12 arquivos RTL) | **0 warnings** |
| Latches inferidos (Yosys) | **0** (antes: 1) |
| Células `$div` / `$mod` / `$mul` | **0** (antes: 1 `$div` de 32 bits + 1 `$mul`) |
| Tri-state fora do topo | **0** (único agora em `top_bms.v:91`) |
| Divisor vs. modelo de referência | **1000 casos aleatórios + divisão por zero, 0 erros** — inclui saturação e ambos os sentidos de corrente |
| Simulação completa do sistema | **38 OK / 4 FALHA** — idêntico ao antes das mudanças, sem regressão |
| Células mapeadas (`bms_top`, flatten) | **1.594** (antes: ~7.000) — redução de ~77% |
| Flip-flops | 193 |

As 4 falhas restantes são as mesmas de antes e **não são do RTL** — são os problemas
de testbench/modelo de bateria descritos nos itens 4.1 a 4.3 do `ANALISE_REVISAO.md`
(a bateria se autodescarrega durante os 9 µs da configuração I2C; e o `preset_en` é
sobrescrito pelo `tick` do modelo antes da FSM conseguir ler). Ficaram fora do escopo
combinado.

---

## O que continua pendente (fora do escopo)

Nada disso impede a síntese, mas vale registrar:

- **I2C sem sincronizadores.** `I2C_SCL` e `I2C_SDA` são assíncronos e ainda são
  amostrados direto na lógica. O `genus_synth.tcl` marca esses caminhos como
  `set_false_path` para a ferramenta não tentar temporizá-los — **isso não corrige
  o problema**, só evita que a síntese trave nele. A correção própria é um
  sincronizador de 2 flip-flops no RTL. Enquanto isso não for feito, o timing do
  I2C está não-verificado.
- **Portas sem carga.** `lim_corrente_max`, `lim_corrente_min` e `SOC_atual` são
  gerados mas não consumidos por ninguém. O `check_design -unloaded` do script vai
  reportá-los; a síntese vai simplesmente apagar a lógica.
- **`bms_battery_rom.v`** continua órfão e apontando para um `battery_data.mem` que
  não existe. Não está no `rtl.f`, então não afeta a síntese.
- **`ST_FAULT` absorvente** e flags sem clear — decisão de projeto, não de síntese.
