`default_nettype none

// ============================================================================
// Package: p8_pkg
// Description: Shared types, opcodes, and packed structures for the 8-stage,
//              3-wide superscalar in-order issue / out-of-order completion
//              (A520 lightweight integer) pipeline (PIPELINE_STAGES == 8).
// ============================================================================
package p8_pkg;

`ifdef XLEN
    localparam int p_xlen         = `XLEN;
`else
    localparam int p_xlen         = 64;
`endif

`ifdef ALKAID_ENABLE_ZBA
    localparam int p_enable_zba    = 1;
`elsif ENABLE_ZBA
    localparam int p_enable_zba    = `ENABLE_ZBA;
`else
    localparam int p_enable_zba    = 0;
`endif
`ifdef ALKAID_ENABLE_ZBB
    localparam int p_enable_zbb    = 1;
`elsif ENABLE_ZBB
    localparam int p_enable_zbb    = `ENABLE_ZBB;
`else
    localparam int p_enable_zbb    = 0;
`endif
`ifdef ALKAID_ENABLE_ZBS
    localparam int p_enable_zbs    = 1;
`elsif ENABLE_ZBS
    localparam int p_enable_zbs    = `ENABLE_ZBS;
`else
    localparam int p_enable_zbs    = 0;
`endif
`ifdef ALKAID_ENABLE_ZBC
    localparam int p_enable_zbc    = 1;
`elsif ENABLE_ZBC
    localparam int p_enable_zbc    = `ENABLE_ZBC;
`else
    localparam int p_enable_zbc    = 0;
`endif
`ifdef ALKAID_ENABLE_ZICOND
    localparam int p_enable_zicond = 1;
`elsif ENABLE_ZICOND
    localparam int p_enable_zicond = `ENABLE_ZICOND;
`else
    localparam int p_enable_zicond = 0;
`endif
    localparam int p_pa_w         = 56;
    localparam int p_uop_w        = 3 * p_xlen + 97; // Exact width of dec_uop_t
    localparam int p_fetch_w      = 3;
    localparam int p_dec_w        = 3;
    localparam int p_issue_w      = 3;
    localparam int p_num_alu_def  = 2;
    localparam int p_num_agu_def  = 2;
    localparam int p_gpr_rd_ports = 6;
    localparam int p_gpr_wr_ports = 3;
    localparam int p_icq_depth    = 24;
    localparam int p_rob_depth    = 32;
    localparam int p_tag_w        = $clog2(p_rob_depth); // 0..15 commit_id
    localparam int p_sbuf_depth   = 8;
    localparam int p_mshr_depth   = 4;
    localparam int p_line_bytes   = 64;
    localparam int p_line_beats   = 8; // 8 x 64-bit AXI beats = 64B

    typedef enum logic [2:0] {
        FU_ALU  = 3'd0,
        FU_BRU  = 3'd1,
        FU_LSU  = 3'd2,
        FU_MUL  = 3'd3,
        FU_DIV  = 3'd4,
        FU_CSR  = 3'd5,
        FU_SYS  = 3'd6,
        FU_NONE = 3'd7
    } fu_type_t;

    typedef enum logic [3:0] {
        ALU_ADD  = 4'd0,
        ALU_SUB  = 4'd1,
        ALU_SLL  = 4'd2,
        ALU_SLT  = 4'd3,
        ALU_SLTU = 4'd4,
        ALU_XOR  = 4'd5,
        ALU_SRL  = 4'd6,
        ALU_SRA  = 4'd7,
        ALU_OR   = 4'd8,
        ALU_AND  = 4'd9,
        ALU_LUI  = 4'd10,
        ALU_AUIPC = 4'd11,
        ALU_ZEXT  = 4'd12
    } alu_op_t;

    typedef enum logic [3:0] {
        BR_NONE = 4'd0,
        BR_BEQ  = 4'd1,
        BR_BNE  = 4'd2,
        BR_BLT  = 4'd3,
        BR_BGE  = 4'd4,
        BR_BLTU = 4'd5,
        BR_BGEU = 4'd6,
        BR_JAL  = 4'd7,
        BR_JALR = 4'd8
    } bru_op_t;

    typedef enum logic [2:0] {
        MEM_BYTE  = 3'd0,
        MEM_HALF  = 3'd1,
        MEM_WORD  = 3'd2,
        MEM_DWORD = 3'd3
    } mem_size_t;

    typedef enum logic [2:0] {
        SYS_NONE       = 3'd0,
        SYS_ECALL      = 3'd1,
        SYS_EBREAK     = 3'd2,
        SYS_MRET       = 3'd3,
        SYS_SRET       = 3'd4,
        SYS_FENCE      = 3'd5,
        SYS_FENCE_I    = 3'd6,
        SYS_SFENCE_VMA = 3'd7
    } sys_op_t;

    // Fetch bundle entry produced by IF2 -> Fetch Buffer -> ID
    typedef struct packed {
        logic               valid;
        logic [p_xlen-1:0]  pc;
        logic [31:0]        inst;
        logic               is_rvc;
        logic               pred_taken;
        logic [p_xlen-1:0]  pred_target;
        logic               exc_valid;
        logic [3:0]         exc_cause;
    } fetch_slot_t;

    // Decoded micro-op produced by ID -> ICQ
    typedef struct packed {
        logic               valid;
        logic [p_xlen-1:0]  pc;
        logic [31:0]        raw_inst;
        logic               is_rvc;
        fu_type_t           fu;
        alu_op_t            alu_op;
        bru_op_t            bru_op;
        logic               is_word_op;   // RV64 *W instructions
        logic               is_load;
        logic               is_store;
        logic               is_amo;
        logic               mem_unsigned;
        mem_size_t          mem_size;
        logic [1:0]         csr_op;       // 00:none, 01:RW, 10:RS, 11:RC
        logic [11:0]        csr_addr;
        logic               csr_use_imm;
        sys_op_t            sys_op;
        logic               is_serial;    // Drain/serialize at IS
        logic [4:0]         rs1;
        logic [4:0]         rs2;
        logic [4:0]         rd;
        logic               rs1_re;
        logic               rs2_re;
        logic               rd_we;
        logic               use_imm;
        logic [p_xlen-1:0]  imm;
        logic               pred_taken;
        logic [p_xlen-1:0]  pred_target;
        logic               exc_valid;
        logic [3:0]         exc_cause;
    } dec_uop_t;

    // Wakeup / bypass broadcast packet (EX1, MEM2, WB -> ICQ & EX1)
    typedef struct packed {
        logic               valid;
        logic [p_tag_w-1:0] tag;
        logic [4:0]         rd;
        logic [p_xlen-1:0]  data;
    } wakeup_pkt_t;

    // Execution completion packet -> WB Commit Ring
    typedef struct packed {
        logic               valid;
        logic [p_tag_w-1:0] tag;
        logic [4:0]         rd;
        logic               rd_we;
        logic [p_xlen-1:0]  data;
        logic               exc_valid;
        logic [3:0]         exc_cause;
        logic [p_xlen-1:0]  tval;
    } wb_pkt_t;

endpackage

`default_nettype wire
