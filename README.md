# Direct-Mapped Cache Controller

A synthesizable Verilog-2001 **Direct-Mapped Cache Controller** implementing a **4 KB**, **Write-Back with Write-Allocate** cache subsystem interfaced to a configurable multi-cycle main memory model.

---

## Deliverables & Report Links

- **Phase I Prototype Video:** *Pending upload — insert Phase I Prototype Video Link here*
- **Final IEEE Report PDF:** [`docs/IEEE_Report.pdf`](docs/IEEE_Report.pdf) *(compiled from [`docs/IEEE_Report.tex`](docs/IEEE_Report.tex))*
- **Final IEEE Report Source:** [`docs/IEEE_Report.tex`](docs/IEEE_Report.tex)

---

## Architecture Summary

- **Organization:** Direct-mapped, 256 cache lines × 16 bytes/line = **4096 bytes (4 KB)**
- **Addressing:** 32-bit byte-addressed bus split into `Tag [31:12]` (20 bits), `Index [11:4]` (8 bits), `Word Offset [3:2]` (2 bits), and `Byte Offset [1:0]` (2 bits)
- **Write Policy:** **Write-Back with Write-Allocate** (dirty tracking per line; write misses fetch the full 128-bit block before updating the targeted 32-bit word)
- **Control FSM:** 4-state Moore/Mealy controller (`IDLE`, `COMPARE_TAG`, `WRITE_BACK`, `ALLOCATE`)
- **Main Memory Model:** 16 KB (`4096 × 32-bit` words) block-addressable memory with a fixed **5-cycle** (`LATENCY = 5`) 128-bit block transfer handshake

See [docs/spec.md](docs/spec.md) for the locked parameter table, ASCII address breakdown, Verilog module interfaces, and FSM transition table.

---

## Results Summary

Performance metrics recorded by `tb/tb_cache_perf.v` in [results/amat_summary.csv](results/amat_summary.csv) (`Hit Time = 1 cycle`, `MEM_LATENCY = 5 cycles`):

| Workload | Accesses | Hits | Misses | Hit Rate (%) | Miss Rate (%) | Avg Miss Penalty (cycles) | AMAT (cycles) | Total Cycles |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `Sequential_RW` | 256 | 224 | 32 | 87.50 | 12.50 | 7.00 | 1.88 | 736 |
| `Stride16_TwoPass` | 512 | 256 | 256 | 50.00 | 50.00 | 7.00 | 4.50 | 2816 |
| `Conflict_Stride4K` | 256 | 0 | 256 | 0.00 | 100.00 | 9.98 | 10.98 | 3066 |
| `Random_8KB` | 256 | 43 | 213 | 16.80 | 83.20 | 7.48 | 7.22 | 2105 |

### Directed Verification Waveform (`sim/cache_waves.vcd`)

Full-run capture of `tb/tb_cache_directed.v` (`T1`–`T11`) illustrating reset, compulsory miss/refill, single-cycle read/write hits, dirty write-back evictions (`mem_we = 1` followed by `mem_we = 0`), clean miss skip, and write-allocate updates:

![Directed Verification Waveform](docs/diagrams/waveform.jpg)

---

## Team Roster & Module Ownership

| Team Member | GitHub | Assigned Deliverables |
| :--- | :--- | :--- |
| **Satyam Singh** | `satyam19-prog` | Repository skeleton, `README.md`, `docs/spec.md`, `src/cache_array.v`, `src/main_memory.v` |
| **Manya Verma** | — | `src/cache_controller.v`, `src/cache_top.v`, `docs/diagrams/*.svg` |
| **Aditya Yadav** | `aristoncodes` | `tb/tb_cache_directed.v`, `tb/tb_cache_perf.v`, `results/amat_summary.csv` |
| **Jigyasu Kalyan** | — | `docs/IEEE_Report.tex`, `README.md`, Phase I Demo Video |

---

## Repository Directory Layout

```text
direct-mapped-cache-controller/
├── README.md                  # Project overview, team ownership, results, and build instructions
├── docs/
│   ├── spec.md                # Locked architecture, port contracts, and FSM transition spec
│   ├── IEEE_Report.tex        # Final IEEE conference project report (Jigyasu Kalyan)
│   └── diagrams/              # Block diagram and FSM transition SVGs (Manya Verma)
├── src/
│   ├── cache_array.v          # 256-line direct-mapped tag/valid/dirty/data storage (Satyam Singh)
│   ├── main_memory.v          # Multi-cycle 128-bit block main memory model (Satyam Singh)
│   ├── cache_controller.v     # 4-state cache FSM controller (Manya Verma)
│   └── cache_top.v            # Top-level cache + memory integration (Manya Verma)
├── tb/
│   ├── tb_cache_directed.v    # Directed functional verification suite (Aditya Yadav)
│   └── tb_cache_perf.v        # Workload performance & AMAT benchmark suite (Aditya Yadav)
├── sim/                       # Simulation binaries (.vvp) and waveform dumps (.vcd)
└── results/                   # Simulation logs, hit/miss reports, and AMAT tables
```

---

## Build & Simulation Commands (Icarus Verilog / GTKWave)

### 1. Syntax & Elaboration Check (Storage & Memory Modules)
```bash
iverilog -g2001 -Wall -t null src/cache_array.v src/main_memory.v
```

### 2. Compile & Run Directed Functional Testbench
```bash
iverilog -g2001 -Wall -o sim/tb_directed.vvp \
  src/cache_array.v src/main_memory.v src/cache_controller.v src/cache_top.v tb/tb_cache_directed.v
vvp sim/tb_directed.vvp
```

### 3. Compile & Run Performance Benchmark Testbench
```bash
iverilog -g2001 -Wall -o sim/tb_perf.vvp \
  src/cache_array.v src/main_memory.v src/cache_controller.v src/cache_top.v tb/tb_cache_perf.v
vvp sim/tb_perf.vvp
```

### 4. Inspect Waveforms in GTKWave
```bash
gtkwave sim/cache_waves.vcd
```
