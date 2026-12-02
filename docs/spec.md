# Direct-Mapped Cache Controller — Locked Architecture & Interface Specification

**Author:** Satyam Singh (`satyam19-prog`)  
**Status:** Locked Baseline Specification (Verilog-2001)

---

## 1. Design Parameters

| Parameter | Value | Description |
| :--- | :--- | :--- |
| `ADDR_WIDTH` | `32` | 32-bit byte-addressed CPU & memory address bus |
| `DATA_WIDTH` | `32` | 32-bit CPU word data width |
| `CACHE_SIZE_BYTES` | `4096` | Total cache data capacity (4 KB) |
| `BLOCK_SIZE_BYTES` | `16` | Cache line / block size (16 bytes) |
| `BLOCK_WIDTH_BITS` | `128` | Cache line width (`16 * 8 = 128` bits) |
| `WORDS_PER_BLOCK` | `4` | 32-bit words per cache line (`16 / 4 = 4`) |
| `NUM_LINES` | `256` | Number of direct-mapped cache lines (`4096 / 16 = 256`) |
| `TAG_WIDTH` | `20` | Upper address tag bits (`32 - 8 - 4 = 20`) |
| `INDEX_WIDTH` | `8` | Cache set/line index bits ($\log_2(256) = 8$) |
| `OFFSET_WIDTH` | `4` | Byte offset within a 16-byte block ($\log_2(16) = 4$) |
| `MEM_WORDS` | `4096` | Main memory depth in 32-bit words (16 KB / 1024 blocks) |
| `MEM_LATENCY_CYCLES` | `5` | Fixed multi-cycle main memory access latency (`LATENCY = 5`) |
| Write Policy | Write-Back + Write-Allocate | Dirty lines are written back only upon eviction; write misses allocate the block before writing the word |

---

## 2. 32-Bit Address Breakdown

```text
 31                                   12 11          4 3      2 1      0
+---------------------------------------+-------------+--------+--------+
|                 Tag                   |    Index    | Word   | Byte   |
|               (20 bits)               |  (8 bits)   | Offset | Offset |
|              addr[31:12]              |  addr[11:4] | [3:2]  | [1:0]  |
+---------------------------------------+-------------+--------+--------+
 \_________________  __________________/ \_____  ____/ \__  __/ \__  __/
                   \/                          \/         \/       \/
                20 bits                      8 bits     2 bits   2 bits
            Tag comparison              Line 0..255   Word 0..3 Byte 0..3
```

### 128-Bit Block Word Mapping

Within every 128-bit cache line (`rdata_block` / `wdata_block`) and 128-bit memory transfer (`mem_rdata` / `mem_wdata`), words are ordered little-endian by `word_offset` (`addr[3:2]`):

| `word_offset` (`addr[3:2]`) | 128-bit Slice | Main Memory Word Index (`MEM_WORDS = 4096`) |
| :--- | :--- | :--- |
| `2'b00` | `block[31:0]` | `{mem_addr[13:4], 2'b00} + 0` |
| `2'b01` | `block[63:32]` | `{mem_addr[13:4], 2'b00} + 1` |
| `2'b10` | `block[95:64]` | `{mem_addr[13:4], 2'b00} + 2` |
| `2'b11` | `block[127:96]` | `{mem_addr[13:4], 2'b00} + 3` |

---

## 3. Locked Module Interface Contracts (Verilog-2001)

### 3.1 `src/cache_array.v` (Owner: Satyam Singh)

Combinational read path for single-cycle tag comparison in `COMPARE_TAG`; synchronous write path on `posedge clk` for reset, CPU write hits, and block refills.

```verilog
module cache_array #(
    parameter ADDR_WIDTH       = 32,
    parameter DATA_WIDTH       = 32,
    parameter CACHE_SIZE_BYTES = 4096,
    parameter BLOCK_SIZE_BYTES = 16
) (
    input  wire         clk,
    input  wire         rst,
    input  wire [7:0]   index,
    input  wire [1:0]   word_offset,
    input  wire [19:0]  tag_in,
    input  wire [31:0]  wdata_word,
    input  wire [127:0] wdata_block,
    input  wire         write_word_en,
    input  wire         write_block_en,
    input  wire         set_dirty,
    input  wire         clear_dirty,
    output wire         hit,
    output wire         valid_out,
    output wire         dirty_out,
    output wire [19:0]  tag_out,
    output wire [31:0]  rdata_word,
    output wire [127:0] rdata_block
);
```

**Behavioral Guarantees:**
- `hit = valid_array[index] && (tag_array[index] == tag_in)` (combinational).
- `valid_out`, `dirty_out`, `tag_out`, `rdata_block`, `rdata_word` reflect `index` combinationally.
- On `posedge clk`:
  - `rst`: clears all 256 `valid_array` and `dirty_array` entries to `1'b0`.
  - `write_block_en`: writes `wdata_block`, sets `tag_array[index] <= tag_in`, `valid_array[index] <= 1'b1`, and clears `dirty_array[index] <= 1'b0` if `clear_dirty` is high.
  - `write_word_en`: overwrites the 32-bit word selected by `word_offset` with `wdata_word`, and sets `dirty_array[index] <= 1'b1` if `set_dirty` is high.

---

### 3.2 `src/main_memory.v` (Owner: Satyam Singh)

Block-addressable multi-cycle main memory model (`MEM_WORDS = 4096` 32-bit words, initialized to `mem[i] = 32'hA000_0000 + i` with optional `+MEM_FILE=<path>` `$readmemh` override).

```verilog
module main_memory #(
    parameter ADDR_WIDTH  = 32,
    parameter BLOCK_WIDTH = 128,
    parameter MEM_WORDS   = 4096,
    parameter LATENCY     = 5
) (
    input  wire         clk,
    input  wire         rst,
    input  wire         mem_req,
    input  wire         mem_we,
    input  wire [31:0]  mem_addr,
    input  wire [127:0] mem_wdata,
    output reg  [127:0] mem_rdata,
    output reg          mem_ready
);
```

**Handshake Timing:**
- `base_word_idx = {mem_addr[13:4], 2'b00}` (`mem_addr[13:4] * 4`).
- Keep `mem_req`, `mem_we`, `mem_addr`, and `mem_wdata` stable while waiting for `mem_ready`.
- After `LATENCY` (`5`) rising clock edges with `mem_req == 1`, `mem_ready` pulses high for **1 clock cycle** (`mem_we == 1` writes `mem_wdata`; `mem_we == 0` drives `mem_rdata`).
- When `mem_req` drops low, `rst` is asserted, or after the 1-cycle `mem_ready` pulse, the internal cycle counter resets to `0` and `mem_ready` de-asserts to `0`.

---

### 3.3 `src/cache_controller.v` (Locked Contract for Manya Verma)

4-state FSM (`IDLE`, `COMPARE_TAG`, `WRITE_BACK`, `ALLOCATE`) bridging the CPU request interface, `cache_array`, and `main_memory`.

```verilog
module cache_controller #(
    parameter ADDR_WIDTH = 32,
    parameter DATA_WIDTH = 32
) (
    input  wire         clk,
    input  wire         rst,
    // CPU interface
    input  wire         cpu_req,
    input  wire         cpu_we,
    input  wire [31:0]  cpu_addr,
    input  wire [31:0]  cpu_wdata,
    output reg  [31:0]  cpu_rdata,
    output reg          cpu_ready,
    // cache_array interface
    output wire [7:0]   index,
    output wire [1:0]   word_offset,
    output wire [19:0]  tag_in,
    output reg  [31:0]  wdata_word,
    output reg  [127:0] wdata_block,
    output reg          write_word_en,
    output reg          write_block_en,
    output reg          set_dirty,
    output reg          clear_dirty,
    input  wire         hit,
    input  wire         valid_out,
    input  wire         dirty_out,
    input  wire [19:0]  tag_out,
    input  wire [31:0]  rdata_word,
    input  wire [127:0] rdata_block,
    // main_memory interface
    output reg          mem_req,
    output reg          mem_we,
    output reg  [31:0]  mem_addr,
    output reg  [127:0] mem_wdata,
    input  wire [127:0] mem_rdata,
    input  wire         mem_ready,
    // Performance monitoring counters
    output reg  [31:0]  hit_count,
    output reg  [31:0]  miss_count
);
```

---

### 3.4 `src/cache_top.v` (Locked Contract for Manya Verma)

Top-level structural integration instantiating `cache_controller`, `cache_array`, and `main_memory`.

```verilog
module cache_top #(
    parameter ADDR_WIDTH       = 32,
    parameter DATA_WIDTH       = 32,
    parameter CACHE_SIZE_BYTES = 4096,
    parameter BLOCK_SIZE_BYTES = 16,
    parameter MEM_WORDS        = 4096,
    parameter MEM_LATENCY      = 5
) (
    input  wire        clk,
    input  wire        rst,
    input  wire        req,
    input  wire        we,
    input  wire [31:0] addr,
    input  wire [31:0] wdata,
    output wire [31:0] rdata,
    output wire        ready
);
```

*(Note: `hit_count` and `miss_count` are maintained on `cache_controller` (`u_controller`) and observed directly by the testbenches via hierarchical references.)*

---

## 4. 4-State FSM Transition Table (`cache_controller.v`)

### State Encoding

| State | Encoding | Role |
| :--- | :--- | :--- |
| `IDLE` | `2'b00` | Wait for `cpu_req`; latch `cpu_we`, `cpu_addr`, and `cpu_wdata` |
| `COMPARE_TAG` | `2'b01` | Evaluate `hit` from `cache_array`; complete hits or dispatch misses |
| `WRITE_BACK` | `2'b10` | Evict dirty cache line (`rdata_block`) to `main_memory` |
| `ALLOCATE` | `2'b11` | Fetch requested 128-bit block from `main_memory` into `cache_array` |

### Transition & Output Table

*Note: Throughout `COMPARE_TAG`, `WRITE_BACK`, and `ALLOCATE`, `cache_array` address inputs are driven from the latched request address (`tag_in = req_addr[31:12]`, `index = req_addr[11:4]`, `word_offset = req_addr[3:2]`).*

| Current State | Condition | Next State | Cache Array Control | Main Memory Control | CPU / Counter Action |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `IDLE` (`2'b00`) | `cpu_req == 1'b0` | `IDLE` | All enables `0` | `mem_req = 0` | `cpu_ready = 0` |
| `IDLE` (`2'b00`) | `cpu_req == 1'b1` | `COMPARE_TAG` | All enables `0` | `mem_req = 0` | Latch `req_we <= cpu_we`, `req_addr <= cpu_addr`, `req_wdata <= cpu_wdata`, `refill_flag <= 0`; `cpu_ready = 0` |
| `COMPARE_TAG` (`2'b01`) | `hit == 1'b1 && req_we == 1'b0` (Read Hit) | `IDLE` | All enables `0` | `mem_req = 0` | `cpu_rdata = rdata_word`, `cpu_ready = 1`; if `!refill_flag`, `hit_count <= hit_count + 1` |
| `COMPARE_TAG` (`2'b01`) | `hit == 1'b1 && req_we == 1'b1` (Write Hit) | `IDLE` | `write_word_en = 1`, `set_dirty = 1`, `wdata_word = req_wdata` | `mem_req = 0` | `cpu_ready = 1`; if `!refill_flag`, `hit_count <= hit_count + 1` |
| `COMPARE_TAG` (`2'b01`) | `hit == 1'b0 && valid_out == 1'b1 && dirty_out == 1'b1` (Dirty Miss) | `WRITE_BACK` | All enables `0` | `mem_req = 0` | `cpu_ready = 0`, `miss_count <= miss_count + 1`, `refill_flag <= 1` |
| `COMPARE_TAG` (`2'b01`) | `hit == 1'b0 && (!valid_out \|\| !dirty_out)` (Clean Miss) | `ALLOCATE` | All enables `0` | `mem_req = 0` | `cpu_ready = 0`, `miss_count <= miss_count + 1`, `refill_flag <= 1` |
| `WRITE_BACK` (`2'b10`) | `mem_ready == 1'b0` | `WRITE_BACK` | All enables `0` | `mem_req = 1`, `mem_we = 1`, `mem_addr = {tag_out, index, 4'b0000}`, `mem_wdata = rdata_block` | `cpu_ready = 0` |
| `WRITE_BACK` (`2'b10`) | `mem_ready == 1'b1` | `ALLOCATE` | All enables `0` | De-assert or switch to read on next cycle (`mem_we = 0`) | `cpu_ready = 0` |
| `ALLOCATE` (`2'b11`) | `mem_ready == 1'b0` | `ALLOCATE` | All enables `0` | `mem_req = 1`, `mem_we = 0`, `mem_addr = {req_addr[31:4], 4'b0000}` | `cpu_ready = 0` |
| `ALLOCATE` (`2'b11`) | `mem_ready == 1'b1` | `COMPARE_TAG` | `write_block_en = 1`, `clear_dirty = 1`, `wdata_block = mem_rdata` | De-assert `mem_req` on transition to `COMPARE_TAG` | `cpu_ready = 0` (CPU read/write completes in `COMPARE_TAG` on the following cycle) |

### Implementation Notes for `cache_controller.v`
1. **Prevent Double Counting Hits After Refill:** Use a 1-bit `refill_flag` register cleared on `IDLE -> COMPARE_TAG` and set on a miss in `COMPARE_TAG`. When `ALLOCATE` transitions back to `COMPARE_TAG` to complete the original read or write, `hit_count` must **not** increment because that access was already counted in `miss_count`.
2. **CPU Handshake:** When `cpu_ready` asserts (`1`) for a transaction, the CPU testbench should drop `cpu_req` (or present the next transaction after observing `cpu_ready == 1` at `posedge clk`).
3. **Synchronous Write Timing:** Asserting `write_block_en = 1` and `clear_dirty = 1` in `ALLOCATE` when `mem_ready == 1` latches the refilled line into `cache_array` on the same `posedge clk` that transitions `ALLOCATE -> COMPARE_TAG`, so `hit` is guaranteed high in `COMPARE_TAG`.

---

## 5. Verification & Testbench Targets (Owner: Aditya Yadav)

### 5.1 `tb/tb_cache_directed.v` — Functional Correctness Suite

Must verify all corner cases against `cache_top`:
1. **Reset & Cold Start:** Verify `cpu_ready == 0`, `hit_count == 0`, `miss_count == 0`, and all lines invalid after reset.
2. **Compulsory Read Miss + Refill:** Read word from uncached address (e.g., `0x0000_0000`), confirm `miss_count == 1`, verify returned word matches `32'hA000_0000`.
3. **Spatial Locality (Read Hit on Remaining Words):** Read offsets `2'b01`, `2'b10`, `2'b11` within the same 16-byte block; confirm single-cycle hits (`hit_count == 3`) without `main_memory` traffic.
4. **Write Hit & Dirty Marking:** Write to a cached word; confirm `hit_count` increments, subsequent read returns the updated word, and `dirty` state is preserved.
5. **Write-Allocate Miss (Clean Line):** Write to an uncached address; verify block is allocated from memory first, target word is updated, and remaining 3 words in the line retain memory values.
6. **Dirty Conflict Eviction (`WRITE_BACK -> ALLOCATE`):** Access a conflicting tag mapping to the same `index` (`addr[11:4]`) after modifying the line; verify evicted data is written back to `main_memory` and verified by later re-reading the evicted address.
7. **Clean Conflict Eviction (`ALLOCATE` only):** Access a conflicting tag on a clean valid line; verify `WRITE_BACK` is skipped (lower latency than dirty miss).
8. **Index Boundary Check:** Verify lines `index = 8'd0` and `index = 8'd255` operate independently without aliasing.

### 5.2 `tb/tb_cache_perf.v` — Performance Characterization Suite

Must drive workload traces through `cache_top` and log metrics to `results/` (and waveforms to `sim/`):
- **Workloads:**
  1. Sequential streaming reads/writes (high spatial locality).
  2. Strided conflict pattern (stride = 4096 bytes, forcing repeated conflict evictions on the same index).
  3. Mixed pseudo-random read/write working-set workload.
- **Reported Metrics:**
  - Total Requests, Total Cycles, `hit_count`, `miss_count`
  - Hit Rate ($\frac{\text{Hits}}{\text{Total}}$) and Miss Rate ($1 - \text{Hit Rate}$)
  - Average Memory Access Time ($\text{AMAT} = \text{Hit Time} + \text{Miss Rate} \times \text{Miss Penalty}$)
