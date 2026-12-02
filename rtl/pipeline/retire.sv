import riscv_uop_pkg::*;

module retire (
  input  logic        clk,
  input  logic        rst_n,

  // From ALU/Compute stage
  input  logic        i_alu_valid,
  input  uop_t        i_alu_uop,
  input  logic [31:0] i_alu_result,

  // From LSU stage
  input logic        i_lsu_valid,
  input uop_t        i_lsu_uop,
  input logic [31:0] i_lsu_load_data,
  // RV32M result. Multi-cycle, so unlike the ALU and LSU it can become
  // ready on a cycle the lane was otherwise busy -- cpu_core stalls ALU0
  // on exactly that cycle to keep this port free. Tied off on lane 1.
  input logic        i_mdu_valid,
  input uop_t        i_mdu_uop,
  input logic [31:0] i_mdu_result,

  // Flush from downstream (e.g. exception) or upstream (branch mispredict)
  input  logic        i_flush,

  // Stall holds the current result.
  input  logic        i_stall,

  // Operand forward to ISSUE 
  output logic [4:0]  o_retire_fwd_rd,           
  output logic [31:0] o_retire_fwd_result,       
  output logic        o_retire_fwd_writes_rd,  // Outputs to next stage (e.g. MEM/Retire)
  
  // To ARF (write-back)
  output logic        o_wb_en,
  output logic [4:0]  o_wb_rd,
  output logic [31:0] o_wb_data,
  output logic        o_retire_valid,
  output logic        o_instret_inc
);

  // ───────────────────────────────────────────────
  // 1. Pipeline Registers (ALU → Retire)
  // ───────────────────────────────────────────────
  logic        valid_q;
  uop_t        uop_q;
  logic [31:0] result_q;

  // An explicit counter write replaces that instruction's automatic increment.
  logic writes_instret;
  assign writes_instret = (uop_q.opcode == OPCODE_SYSTEM)
                        && (uop_q.funct3 != 3'b000)
                        && ((uop_q.imm[11:0] == 12'hB02) ||
                            (uop_q.imm[11:0] == 12'hB82))
                        && ((uop_q.funct3[1:0] == 2'b01) || (uop_q.rs1 != 5'd0));
  assign o_retire_valid = valid_q && !i_stall && !i_flush;
  assign o_instret_inc = o_retire_valid && !writes_instret;

  // i_flush is a synchronous clear, kept out of the async-reset condition --
  // see the note in alu_stage.sv.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q       <= 1'b0;
      uop_q         <= '0;
      result_q  <= '0;
    end
    else if (i_flush) begin
      valid_q       <= 1'b0;
      uop_q         <= '0;
      result_q  <= '0;
    end
    else if (!i_stall) begin
      // MDU has priority; cpu_core holds any coincident ALU0 result.
      if (i_mdu_valid) begin
        valid_q   <= 1'b1;
        uop_q     <= i_mdu_uop;
        result_q  <= i_mdu_result;
      end
      else if (i_alu_valid) begin
        valid_q   <= 1'b1;
        uop_q     <= i_alu_uop;
        result_q  <= i_alu_result;
      end
      else if (i_lsu_valid) begin
        valid_q   <= 1'b1;
        uop_q     <= i_lsu_uop;
        result_q  <= i_lsu_load_data;
      end
      else begin
        valid_q   <= 1'b0;
        uop_q     <= '0;
        result_q  <= '0;
      end
    end
    // else stall → hold current values
  end
  // ───────────────────────────────────────────────
  // 2. Operand forwarding to ISSUE Stage
  // ───────────────────────────────────────────────
  assign    o_retire_fwd_rd         = uop_q.rd;
  assign    o_retire_fwd_result     = result_q;
  assign    o_retire_fwd_writes_rd  = uop_q.writes_rd;

  // ───────────────────────────────────────────────
  // 3. Register Write-Back (to ARF)
  // ───────────────────────────────────────────────
  always_comb begin
    o_wb_en   = valid_q && uop_q.writes_rd && !i_flush;
    o_wb_rd   = uop_q.rd;
    o_wb_data = result_q;
  end

endmodule
