//==============================================================================
// Module      : cache_controller
// Author      : Manya Verma (implementation)
// Description : 4‑state FSM (IDLE, COMPARE_TAG, WRITE_BACK, ALLOCATE) for a
//               direct‑mapped write‑back/write‑allocate cache. Implements the
//               behavior defined in the project specification.
//==============================================================================

module cache_controller #(    // parameters are kept generic for reuse
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32
) (
    input  wire          clk,
    input  wire          rst,
    // CPU interface
    input  wire          cpu_req,
    input  wire          cpu_we,
    input  wire [31:0]   cpu_addr,
    input  wire [31:0]   cpu_wdata,
    output reg  [31:0]   cpu_rdata,
    output reg           cpu_ready,
    // cache_array interface (combinational read ports)
    output wire [7:0]    index,
    output wire [1:0]    word_offset,
    output wire [19:0]   tag_in,
    output reg  [31:0]   wdata_word,
    output reg  [127:0]  wdata_block,
    output reg           write_word_en,
    output reg           write_block_en,
    output reg           set_dirty,
    output reg           clear_dirty,
    input  wire          hit,
    input  wire          valid_out,
    input  wire          dirty_out,
    input  wire [19:0]   tag_out,
    input  wire [31:0]   rdata_word,
    input  wire [127:0]  rdata_block,
    // main_memory interface
    output reg           mem_req,
    output reg           mem_we,
    output reg  [31:0]   mem_addr,
    output reg  [127:0]  mem_wdata,
    input  wire [127:0]  mem_rdata,
    input  wire          mem_ready,
    // performance counters
    output reg [31:0]    hit_count,
    output reg [31:0]    miss_count
);

    //==========================================================================
    // State encoding and registers
    //==========================================================================
    localparam STATE_IDLE        = 2'b00;
    localparam STATE_COMPARE_TAG = 2'b01;
    localparam STATE_WRITE_BACK  = 2'b10;
    localparam STATE_ALLOCATE    = 2'b11;

    reg [1:0] state_reg, state_next;

    //==========================================================================
    // Latched CPU request (valid for the duration of a transaction)
    //==========================================================================
    reg        req_we_latched;
    reg [31:0] req_addr_latched;
    reg [31:0] req_wdata_latched;
    reg        refill_flag;          // indicates we are on a refill path

    //==========================================================================
    // Address decoding (combinational from latched address)
    //==========================================================================
    assign index       = req_addr_latched[11:4];
    assign word_offset = req_addr_latched[3:2];
    assign tag_in      = req_addr_latched[31:12];

    //==========================================================================
    // FSM next‑state logic
    //==========================================================================
    always @* begin
        // default values – keep everything de‑asserted unless explicitly set
        state_next       = state_reg;
        // control signals default (pulse style)
        write_word_en    = 1'b0;
        write_block_en   = 1'b0;
        set_dirty        = 1'b0;
        clear_dirty      = 1'b0;
        mem_req          = 1'b0;
        mem_we           = 1'b0;
        mem_addr         = 32'b0;
        mem_wdata        = 128'b0;
        cpu_rdata        = 32'b0;
        cpu_ready        = 1'b0;
        wdata_word       = 32'b0;
        wdata_block      = 128'b0;
        // default counters – only updated in sequential block

        case (state_reg)
            STATE_IDLE: begin
                if (cpu_req) begin
                    // latch request
                    state_next = STATE_COMPARE_TAG;
                end else begin
                    state_next = STATE_IDLE;
                end
                // all enables stay low, cpu_ready stays low
            end
            STATE_COMPARE_TAG: begin
                // hit path – read or write hit
                if (hit) begin
                    // read hit
                    if (!req_we_latched) begin
                        cpu_rdata  = rdata_word;
                        cpu_ready  = 1'b1;
                        state_next = STATE_IDLE;
                    end else begin // write hit
                        // single‑cycle write_word enable & dirty set
                        write_word_en = 1'b1;
                        wdata_word    = req_wdata_latched;
                        set_dirty     = 1'b1;
                        cpu_ready     = 1'b1;
                        state_next    = STATE_IDLE;
                    end
                end else begin // miss handling
                    // count miss now
                    // transition based on cleanliness
                    if (valid_out && dirty_out) begin
                        // dirty line – need write‑back first
                        state_next = STATE_WRITE_BACK;
                    end else begin
                        // clean or invalid – allocate directly
                        state_next = STATE_ALLOCATE;
                    end
                end
            end
            STATE_WRITE_BACK: begin
                // drive memory write request for the evicted block
                mem_req   = 1'b1;
                mem_we    = 1'b1;
                mem_addr  = {tag_out, index, 4'b0000}; // block address (byte aligned)
                mem_wdata = rdata_block;
                if (mem_ready) begin
                    // after write‑back completes, go to allocate
                    state_next = STATE_ALLOCATE;
                end else begin
                    state_next = STATE_WRITE_BACK;
                end
                cpu_ready = 1'b0; // CPU still waiting
            end
            STATE_ALLOCATE: begin
                // drive memory read request for the needed block
                mem_req  = 1'b1;
                mem_we   = 1'b0;
                mem_addr = {req_addr_latched[31:4], 4'b0000};
                if (mem_ready) begin
                    // write the fetched block into cache array (clean line)
                    write_block_en = 1'b1;
                    clear_dirty    = 1'b1;
                    wdata_block    = mem_rdata;
                    // after write, go back to compare to finish original request
                    state_next = STATE_COMPARE_TAG;
                end else begin
                    state_next = STATE_ALLOCATE;
                end
                cpu_ready = 1'b0;
            end
            default: state_next = STATE_IDLE;
        endcase
    end

    //==========================================================================
    // Sequential state register & request latching
    //==========================================================================
    always @(posedge clk) begin
        if (rst) begin
            state_reg        <= STATE_IDLE;
            req_we_latched   <= 1'b0;
            req_addr_latched <= 32'b0;
            req_wdata_latched<= 32'b0;
            refill_flag      <= 1'b0;
            hit_count        <= 32'b0;
            miss_count       <= 32'b0;
        end else begin
            state_reg <= state_next;
            // Latch request on transition from IDLE to COMPARE_TAG
            if (state_reg == STATE_IDLE && cpu_req) begin
                req_we_latched    <= cpu_we;
                req_addr_latched  <= cpu_addr;
                req_wdata_latched <= cpu_wdata;
                refill_flag       <= 1'b0; // cleared for a fresh transaction
            end
            // Counters – careful to not double‑count after refill
            if (state_reg == STATE_COMPARE_TAG && state_next == STATE_IDLE) begin
                // transaction finished – either hit or write‑back completed
                // Refill retry after a miss is not a hit (spec note 4.1)
                if (hit && !refill_flag) begin
                    hit_count <= hit_count + 1'b1;
                end else begin
                    // miss was already counted when we entered miss path
                end
            end
            if (state_reg == STATE_COMPARE_TAG && (state_next == STATE_WRITE_BACK || state_next == STATE_ALLOCATE)) begin
                miss_count <= miss_count + 1'b1;
                refill_flag <= 1'b1; // indicate we are on a miss refill path
            end
        end
    end

    //==========================================================================
    // Output assignments (pulse style – already driven in combinational block)
    //==========================================================================
    // All control signals are already assigned above as combinational outputs.
    // No additional sequential logic required.

endmodule
