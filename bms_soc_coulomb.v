// Módulo: bms_soc_coulomb

// Estimador de Estado de Carga (SOC - State of Charge) utilizando Contagem de Coulombs (Coulomb Counting).

// O módulo calcula a variação do SOC a partir da corrente medida e da capacidade nominal da bateria.
//
// Funcionamento:
// - Quando I_DIR = 1, considera que a bateria está carregando e o SOC aumenta.
// - Quando I_DIR = 0, considera que a bateria está descarregando e o SOC diminui.
// - O SOC é limitado entre 0 e SOC_FULL_SCALE.
// - A atualização ocorre apenas quando sample_tick é ativado.
// - Em reset, o SOC inicia em 100% (SOC_FULL_SCALE).
//
// ---------------------------------------------------------------------------
// NOTA DE SINTETIZABILIDADE
// ---------------------------------------------------------------------------
// A versão anterior calculava
//
//     delta_soc = (I_reg * SAMPLE_TIME * SOC_FULL_SCALE) / capacidade_nom;
//
// dentro de um bloco combinacional. Como capacidade_nom vem da ROM (é
// configurável por I2C em tempo de execução), essa expressão infere um
// DIVISOR COMBINACIONAL de 32 bits — aproximadamente 5.000 células, ~70% de
// todo o projeto, num único caminho combinacional que domina o timing.
//
// Aqui a divisão foi substituída por um DIVISOR SEQUENCIAL (restoring
// divider) de QW iterações, uma por ciclo de clock:
//
//   1) O numerador é I_reg * K_CONST, onde K_CONST = SAMPLE_TIME *
//      SOC_FULL_SCALE é uma CONSTANTE de elaboração. Multiplicação por
//      constante vira shift-add na síntese — não instancia multiplicador.
//
//   2) Antes de dividir, testa-se se o quociente caberia em QW = 10 bits:
//         numerador >= capacidade_nom * 2^10   ->   satura em DELTA_MAX
//      O teste é apenas um deslocamento e um comparador. Como o SOC satura
//      em SOC_FULL_SCALE de qualquer forma, um delta acima de 1023 já
//      significa "esvaziou/encheu por completo" — nenhuma informação é
//      perdida com a saturação.
//
//   3) Garantido que o quociente cabe em QW bits, os SEED_W bits altos do
//      numerador são necessariamente menores que o divisor, então servem
//      diretamente como resto inicial e bastam QW iterações.
//
// Latência: QW + 1 = 11 ciclos entre sample_tick e a atualização do SOC.
// A varredura completa da FSM leva 12 ciclos (1 READ + 4 OV + 4 UV + 1 OT +
// 1 LK + 1 CALC), ou seja, a divisão sempre termina antes do próximo
// sample_tick. O sinal div_busy protege o caso de a FSM ser encurtada no
// futuro: um tick que chegue com o divisor ocupado é simplesmente ignorado
// em vez de corromper a conta.
// ---------------------------------------------------------------------------

module bms_soc_coulomb #(
    // Valor correspondente a 100% de carga
    parameter integer SOC_FULL_SCALE = 1000,

    // Intervalo de amostragem utilizado no cálculo
    parameter integer SAMPLE_TIME = 1
) (
    // Clock principal do sistema
    input wire sys_clk,

    // Reset assíncrono
    input wire sys_rst,

    // Pulso que indica o momento de atualizar o SOC
    input wire sample_tick,

    // Direção da corrente
    // 1 = carregando
    // 0 = descarregando
    input wire I_DIR,

    // Corrente medida da bateria
    input wire [9:0] I_reg,

    // Capacidade nominal da bateria
    input wire [9:0] capacidade_nom,

    // Saída com o valor atual do SOC
    output reg [9:0] SOC_DATA_OUT,

    // Registrador interno contendo o SOC atual
    output reg [9:0] SOC_atual
);

    // -------------------------------------------------------------------------
    // Função constante ceil(log2(n)).
    // Usada no lugar de $clog2 para que o módulo continue sendo Verilog-2001
    // puro — assim o Genus pode ler o projeto com "read_hdl -language v2001"
    // sem depender de construções de 2005. Funções constantes são resolvidas
    // em tempo de elaboração e não geram lógica.
    // -------------------------------------------------------------------------
    function integer clogb2;
        input integer valor;
        integer i;
        begin
            clogb2 = 0;
            for (i = valor - 1; i > 0; i = i >> 1)
                clogb2 = clogb2 + 1;
        end
    endfunction

    // -------------------------------------------------------------------------
    // Constantes derivadas — todas resolvidas em tempo de elaboração.
    // -------------------------------------------------------------------------
    localparam integer K_NUM  = SAMPLE_TIME * SOC_FULL_SCALE; // 1000
    localparam integer KW     = clogb2(K_NUM + 1);            // 10
    localparam integer NUM_W  = 10 + KW;                      // 20 (largura do numerador)
    localparam integer QW     = 10;                           // bits de quociente calculados
    localparam integer SEED_W = NUM_W - QW;                   // 10 (resto inicial)
    localparam integer REM_W  = (SEED_W + 1 > 11) ? (SEED_W + 1) : 11;
    localparam integer CNT_W  = clogb2(QW + 1);               // 4

    localparam [KW-1:0]    K_CONST   = K_NUM;
    localparam [9:0]       SOC_MAX   = SOC_FULL_SCALE;
    localparam [9:0]       DELTA_MAX = 10'd1023;
    localparam [CNT_W-1:0] CNT_INIT  = QW;
    localparam [CNT_W-1:0] CNT_UM    = 1;

    // -------------------------------------------------------------------------
    // Numerador: multiplicação por CONSTANTE (vira shift-add na síntese).
    // -------------------------------------------------------------------------
    wire [NUM_W-1:0] numerador = I_reg * K_CONST;

    // Teste de saturação: o quociente cabe em QW bits?
    //   quociente >= 2^QW  <=>  numerador >= capacidade_nom * 2^QW
    // Apenas um deslocamento por constante e um comparador.
    wire [NUM_W:0] den_x_2q = {{(NUM_W + 1 - 10){1'b0}}, capacidade_nom} << QW;
    wire           satura   = ({1'b0, numerador} >= den_x_2q);
    wire           cap_zero = (capacidade_nom == 10'd0);

    // -------------------------------------------------------------------------
    // Estado do divisor sequencial
    // -------------------------------------------------------------------------
    reg [REM_W-1:0] rem_reg;   // resto parcial
    reg [QW-1:0]    quo_reg;   // quociente parcial (entra o numerador baixo)
    reg [9:0]       den_reg;   // divisor congelado no início da conta
    reg [CNT_W-1:0] cnt;       // iterações restantes
    reg             div_busy;

    reg             sample_d;  // detector de borda do sample_tick
    reg             dir_reg;   // I_DIR congelado no início da conta
    reg             apply;     // pulso de 1 ciclo: delta_apl pronto
    reg [9:0]       delta_apl; // variação de SOC a aplicar

    wire sample_rise = sample_tick & ~sample_d;

    // Um passo do algoritmo restoring: desloca {resto, quociente} e subtrai
    // o divisor quando couber.
    wire [REM_W-1:0] den_ext   = {{(REM_W - 10){1'b0}}, den_reg};
    wire [REM_W-1:0] rem_shift = {rem_reg[REM_W-2:0], quo_reg[QW-1]};
    wire             rem_ge    = (rem_shift >= den_ext);
    wire [REM_W-1:0] rem_sub   = rem_shift - den_ext;

    // -------------------------------------------------------------------------
    // Aplicação do resultado no SOC — aritmética toda em 10/11 bits, com
    // saturação explícita nos dois sentidos (sem underflow silencioso).
    // -------------------------------------------------------------------------
    wire [10:0] soc_mais  = {1'b0, SOC_atual} + {1'b0, delta_apl};
    wire [9:0]  soc_carga = (soc_mais > {1'b0, SOC_MAX}) ? SOC_MAX : soc_mais[9:0];
    wire [9:0]  soc_desc  = (SOC_atual > delta_apl) ? (SOC_atual - delta_apl) : 10'd0;
    wire [9:0]  soc_next  = dir_reg ? soc_carga : soc_desc;

    // -------------------------------------------------------------------------
    // Lógica sequencial única: detector de borda, divisor e atualização do SOC.
    // -------------------------------------------------------------------------
    always @(posedge sys_clk or posedge sys_rst) begin
        if (sys_rst) begin
            SOC_atual    <= SOC_MAX;
            SOC_DATA_OUT <= SOC_MAX;

            rem_reg   <= {REM_W{1'b0}};
            quo_reg   <= {QW{1'b0}};
            den_reg   <= 10'd0;
            cnt       <= {CNT_W{1'b0}};
            div_busy  <= 1'b0;
            sample_d  <= 1'b0;
            dir_reg   <= 1'b0;
            apply     <= 1'b0;
            delta_apl <= 10'd0;

        end else begin
            sample_d <= sample_tick;
            apply    <= 1'b0;

            // ---- Aplica o resultado pronto no ciclo anterior ----
            if (apply) begin
                SOC_atual    <= soc_next;
                SOC_DATA_OUT <= soc_next;
            end

            if (div_busy) begin
                // ---- Uma iteração restoring por ciclo ----
                rem_reg <= rem_ge ? rem_sub : rem_shift;
                quo_reg <= {quo_reg[QW-2:0], rem_ge};
                cnt     <= cnt - 1'b1;

                if (cnt == CNT_UM) begin
                    div_busy  <= 1'b0;
                    delta_apl <= {quo_reg[QW-2:0], rem_ge};
                    apply     <= 1'b1;
                end

            end else if (sample_rise) begin
                dir_reg <= I_DIR;

                if (cap_zero) begin
                    // Evita divisão por zero: nenhuma variação de SOC.
                    delta_apl <= 10'd0;
                    apply     <= 1'b1;

                end else if (satura) begin
                    // Quociente não cabe em QW bits — o SOC satura de
                    // qualquer forma, então nem vale a pena dividir.
                    delta_apl <= DELTA_MAX;
                    apply     <= 1'b1;

                end else begin
                    // Garantido: numerador[NUM_W-1:QW] < capacidade_nom,
                    // logo serve como resto inicial e bastam QW iterações.
                    rem_reg  <= {{(REM_W - SEED_W){1'b0}}, numerador[NUM_W-1:QW]};
                    quo_reg  <= numerador[QW-1:0];
                    den_reg  <= capacidade_nom;
                    cnt      <= CNT_INIT;
                    div_busy <= 1'b1;
                end
            end
        end
    end

endmodule
