#ifndef RUNIDBG_FFI_H
#define RUNIDBG_FFI_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct RunidbgSession RunidbgSession;
typedef struct RunidbgCancelToken RunidbgCancelToken;

/* Row flags bitmask */
#define RUNIDBG_ROW_CALL       (1u << 0)
#define RUNIDBG_ROW_RET        (1u << 1)
#define RUNIDBG_ROW_BRANCH     (1u << 2)
#define RUNIDBG_ROW_MEM_READ   (1u << 3)
#define RUNIDBG_ROW_MEM_WRITE  (1u << 4)
#define RUNIDBG_ROW_HLE        (1u << 5)
#define RUNIDBG_ROW_SVC        (1u << 6)
#define RUNIDBG_ROW_INDIRECT   (1u << 7)

typedef struct {
    uint64_t idx;
    uint32_t seq;
    uint32_t opcode;
    uint64_t pc;
    uint32_t flags;
    uint32_t _pad;
    uint64_t mem_addr;       /* First memory R/W address if any, else 0 */
    uint32_t mem_size;       /* First memory R/W size in bytes if any, else 0 */
    uint32_t _pad2;
    const char *module_loc;  /* e.g. "libtarget.so+0x1b7990" or "" */
    const char *mnemonic;    /* e.g. "blr" */
    const char *operands;    /* e.g. "x8" */
    const char *annotation;  /* reg delta + mem/hle inline summary */
} RunidbgRow;

typedef struct {
    const RunidbgRow *rows;
    size_t len;
} RunidbgRowBatch;

/* Session lifecycle */
RunidbgSession *runidbg_session_open(const char *path, uint64_t fallback_base, char **err_out);
void runidbg_session_close(RunidbgSession *sess);
uint64_t runidbg_session_total_insns(const RunidbgSession *sess);

/* Optional ELF attachment for symbols and decompile --fold-rodata */
int32_t runidbg_session_attach_elf(
    const RunidbgSession *sess,
    const char *elf_path,
    uint64_t base_override,
    char **err_out
);
int32_t runidbg_session_clear_elfs(const RunidbgSession *sess);

/* Cooperative cancellation token */
RunidbgCancelToken *runidbg_cancel_token_new(void);
void runidbg_cancel_token_cancel(const RunidbgCancelToken *tok);
void runidbg_cancel_token_free(RunidbgCancelToken *tok);

/* Hot-path virtualized disassembly row batch */
RunidbgRowBatch *runidbg_fetch_rows(const RunidbgSession *sess, uint64_t start_idx, size_t count);
void runidbg_rows_free(RunidbgRowBatch *batch);

/* JSON-encoded analysis endpoints (caller frees returned string via runidbg_string_free) */
char *runidbg_session_info_json(const RunidbgSession *sess);
char *runidbg_analyze_funcs_json(const RunidbgSession *sess, size_t top_n);
char *runidbg_analyze_calltree_json(const RunidbgSession *sess, size_t max_depth, size_t min_insns);
char *runidbg_scan_strings_json(
    const RunidbgSession *sess,
    size_t min_len,
    bool only_writes,
    bool final_only,
    bool dedup_addr,
    const char *filter,
    size_t limit
);
char *runidbg_scan_crypto_json(const RunidbgSession *sess);
char *runidbg_search_json(
    const RunidbgSession *sess,
    const char *query_json,
    const RunidbgCancelToken *cancel_tok
);
char *runidbg_regs_at_json(const RunidbgSession *sess, uint64_t idx);
char *runidbg_mem_at_json(const RunidbgSession *sess, uint64_t addr, size_t len, uint64_t idx);
char *runidbg_run_taint_json(
    const RunidbgSession *sess,
    const char *req_json,
    const RunidbgCancelToken *cancel_tok
);
char *runidbg_run_decompile_json(
    const RunidbgSession *sess,
    const char *req_json,
    const RunidbgCancelToken *cancel_tok
);

/* Memory deallocation for any char* returned by runidbg_* */
void runidbg_string_free(char *s);

#ifdef __cplusplus
}
#endif

#endif /* RUNIDBG_FFI_H */
