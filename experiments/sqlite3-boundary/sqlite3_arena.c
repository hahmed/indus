/*
 * Run-owned C arena over real libsqlite3 for Indus's fixed-word native ABI.
 * No Ruby VALUE, no callbacks, no conservative scanning, no managed pointers.
 */
#include <sqlite3.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

struct sqlite3_db_record {
    struct sqlite3_db_record *next;
    sqlite3 *db;
    int closed;
};

struct sqlite3_stmt_record {
    struct sqlite3_stmt_record *next;
    sqlite3_stmt *stmt;
    struct sqlite3_db_record *db_rec;
    int closed;
    int done;
    char *remainder;
};

struct sqlite3_arena {
    struct sqlite3_db_record *dbs;
    struct sqlite3_stmt_record *stmts;
};

static int g_arena_releases = 0;
static int g_auto_finalized = 0;
static int g_auto_closed = 0;

void indus_sqlite3_reset_counters(void) {
    g_arena_releases = 0;
    g_auto_finalized = 0;
    g_auto_closed = 0;
}

int indus_sqlite3_arena_releases(void) { return g_arena_releases; }
int indus_sqlite3_auto_finalized(void) { return g_auto_finalized; }
int indus_sqlite3_auto_closed(void) { return g_auto_closed; }

size_t indus_sqlite3_header_version_number(void) {
    return (size_t)SQLITE_VERSION_NUMBER;
}

size_t indus_sqlite3_libversion_number(void) {
    return (size_t)sqlite3_libversion_number();
}

void *indus_sqlite3_libversion(void) {
    return (void *)sqlite3_libversion();
}

int indus_sqlite3_threadsafe(void) {
    return sqlite3_threadsafe();
}

void *indus_sqlite3_arena_new(void) {
    sqlite3_initialize();
    return calloc(1, sizeof(struct sqlite3_arena));
}

void indus_sqlite3_arena_free(void *pointer) {
    struct sqlite3_arena *arena = pointer;
    if (!arena) return;

    /* Finalize all remaining statements before closing databases. */
    struct sqlite3_stmt_record *stmt = arena->stmts;
    while (stmt) {
        struct sqlite3_stmt_record *next = stmt->next;
        if (stmt->stmt) {
            sqlite3_finalize(stmt->stmt);
            stmt->stmt = NULL;
            g_auto_finalized++;
        }
        free(stmt->remainder);
        stmt->remainder = NULL;
        free(stmt);
        stmt = next;
    }
    arena->stmts = NULL;

    struct sqlite3_db_record *db = arena->dbs;
    while (db) {
        struct sqlite3_db_record *next = db->next;
        if (db->db) {
            sqlite3_close_v2(db->db);
            db->db = NULL;
            g_auto_closed++;
        }
        free(db);
        db = next;
    }
    arena->dbs = NULL;

    g_arena_releases++;
    free(arena);
}

int indus_sqlite3_arena_open_dbs(void *pointer) {
    struct sqlite3_arena *arena = pointer;
    if (!arena) return -1;
    int count = 0;
    for (struct sqlite3_db_record *db = arena->dbs; db; db = db->next) {
        if (db->db && !db->closed) count++;
    }
    return count;
}

int indus_sqlite3_arena_open_stmts(void *pointer) {
    struct sqlite3_arena *arena = pointer;
    if (!arena) return -1;
    int count = 0;
    for (struct sqlite3_stmt_record *stmt = arena->stmts; stmt; stmt = stmt->next) {
        if (stmt->stmt && !stmt->closed) count++;
    }
    return count;
}

void *indus_sqlite3_db_alloc(void *pointer) {
    struct sqlite3_arena *arena = pointer;
    if (!arena) return NULL;
    struct sqlite3_db_record *rec = calloc(1, sizeof(*rec));
    if (!rec) return NULL;
    rec->closed = 1;
    rec->next = arena->dbs;
    arena->dbs = rec;
    return rec;
}

void *indus_sqlite3_stmt_alloc(void *pointer) {
    struct sqlite3_arena *arena = pointer;
    if (!arena) return NULL;
    struct sqlite3_stmt_record *rec = calloc(1, sizeof(*rec));
    if (!rec) return NULL;
    rec->closed = 1;
    rec->next = arena->stmts;
    arena->stmts = rec;
    return rec;
}

int indus_sqlite3_open_v2(void *db_ptr, const char *filename, int flags, const char *zvfs) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !filename) return SQLITE_MISUSE;
    if (rec->db) {
        sqlite3_close_v2(rec->db);
        rec->db = NULL;
    }
    int rc = sqlite3_open_v2(filename, &rec->db, flags, zvfs);
    if (rc == SQLITE_OK) {
        rec->closed = 0;
    } else {
        rec->closed = 1;
    }
    return rc;
}

int indus_sqlite3_db_close(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec) return SQLITE_MISUSE;
    if (!rec->db || rec->closed) return SQLITE_OK;
    int rc = sqlite3_close_v2(rec->db);
    if (rc == SQLITE_OK) {
        rec->db = NULL;
        rec->closed = 1;
    }
    return rc;
}

int indus_sqlite3_db_closed(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return 1;
    return 0;
}

int indus_sqlite3_db_changes(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return -1;
    return sqlite3_changes(rec->db);
}

int indus_sqlite3_db_total_changes(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return -1;
    return sqlite3_total_changes(rec->db);
}

size_t indus_sqlite3_db_last_insert_rowid(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return 0;
    return (size_t)sqlite3_last_insert_rowid(rec->db);
}

int indus_sqlite3_db_errcode(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db) return SQLITE_MISUSE;
    return sqlite3_errcode(rec->db);
}

void *indus_sqlite3_db_errmsg(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db) return (void *)"database is closed";
    const char *msg = sqlite3_errmsg(rec->db);
    return (void *)(msg ? msg : "");
}

int indus_sqlite3_db_busy_timeout(void *db_ptr, int ms) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return SQLITE_MISUSE;
    return sqlite3_busy_timeout(rec->db, ms);
}

int indus_sqlite3_db_extended_result_codes(void *db_ptr, int onoff) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return SQLITE_MISUSE;
    return sqlite3_extended_result_codes(rec->db, onoff);
}

int indus_sqlite3_db_autocommit(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return 1;
    return sqlite3_get_autocommit(rec->db);
}

int indus_sqlite3_db_disable_quirk_mode(void *db_ptr) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return SQLITE_MISUSE;
    int rc = sqlite3_db_config(rec->db, SQLITE_DBCONFIG_DQS_DDL, 0, (void *)0);
    if (rc != SQLITE_OK) return rc;
    return sqlite3_db_config(rec->db, SQLITE_DBCONFIG_DQS_DML, 0, (void *)0);
}

void *indus_sqlite3_db_filename(void *db_ptr, const char *db_name) {
    struct sqlite3_db_record *rec = db_ptr;
    if (!rec || !rec->db || rec->closed) return NULL;
    return (void *)sqlite3_db_filename(rec->db, db_name ? db_name : "main");
}

int indus_sqlite3_stmt_prepare(void *stmt_ptr, void *db_ptr, const char *sql, size_t sql_len) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    struct sqlite3_db_record *drec = db_ptr;
    if (!srec || !drec || !drec->db || drec->closed || !sql) return SQLITE_MISUSE;
    if (sql_len > (size_t)INT_MAX) return SQLITE_TOOBIG;
    if (srec->stmt) {
        sqlite3_finalize(srec->stmt);
        srec->stmt = NULL;
    }
    free(srec->remainder);
    srec->remainder = NULL;
    srec->db_rec = drec;
    srec->done = 0;

    const char *tail = NULL;
    int rc = sqlite3_prepare_v2(drec->db, sql, (int)sql_len, &srec->stmt, &tail);
    if (rc != SQLITE_OK) {
        srec->closed = 1;
        return rc;
    }
    if (srec->stmt == NULL) {
        srec->closed = 1;
    } else {
        srec->closed = 0;
    }
    if (tail && tail >= sql && (size_t)(tail - sql) <= sql_len) {
        size_t rem_len = sql_len - (size_t)(tail - sql);
        srec->remainder = malloc(rem_len + 1);
        if (srec->remainder) {
            memcpy(srec->remainder, tail, rem_len);
            srec->remainder[rem_len] = '\0';
        }
    }
    return SQLITE_OK;
}

void *indus_sqlite3_stmt_remainder(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->remainder) return (void *)"";
    return srec->remainder;
}

int indus_sqlite3_stmt_close(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec) return SQLITE_MISUSE;
    if (!srec->stmt || srec->closed) {
        srec->closed = 1;
        return SQLITE_OK;
    }
    int rc = sqlite3_finalize(srec->stmt);
    srec->stmt = NULL;
    srec->closed = 1;
    return rc;
}

int indus_sqlite3_stmt_closed(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return 1;
    return 0;
}

int indus_sqlite3_stmt_done(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec) return 1;
    return srec->done ? 1 : 0;
}

int indus_sqlite3_stmt_reset(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    int rc = sqlite3_reset(srec->stmt);
    if (rc == SQLITE_OK) {
        srec->done = 0;
    }
    return rc;
}

int indus_sqlite3_stmt_clear_bindings(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    return sqlite3_clear_bindings(srec->stmt);
}

int indus_sqlite3_stmt_bind_parameter_count(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return 0;
    return sqlite3_bind_parameter_count(srec->stmt);
}

int indus_sqlite3_stmt_bind_parameter_index(void *stmt_ptr, const char *name) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed || !name) return 0;
    return sqlite3_bind_parameter_index(srec->stmt, name);
}

int indus_sqlite3_stmt_bind_null(void *stmt_ptr, int idx) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    return sqlite3_bind_null(srec->stmt, idx);
}

int indus_sqlite3_stmt_bind_int64(void *stmt_ptr, int idx, size_t val) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    return sqlite3_bind_int64(srec->stmt, idx, (sqlite3_int64)val);
}

int indus_sqlite3_stmt_bind_text(void *stmt_ptr, int idx, const char *data, size_t len) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    if (len > (size_t)INT_MAX) return SQLITE_TOOBIG;
    return sqlite3_bind_text(srec->stmt, idx, data ? data : "", (int)len, SQLITE_TRANSIENT);
}

int indus_sqlite3_stmt_bind_blob(void *stmt_ptr, int idx, const void *data, size_t len) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    if (len > (size_t)INT_MAX) return SQLITE_TOOBIG;
    return sqlite3_bind_blob(srec->stmt, idx, data ? data : "", (int)len, SQLITE_TRANSIENT);
}

int indus_sqlite3_stmt_step(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_MISUSE;
    if (srec->done) return SQLITE_DONE;
    int rc = sqlite3_step(srec->stmt);
    if (rc == SQLITE_DONE) {
        srec->done = 1;
    }
    return rc;
}

int indus_sqlite3_stmt_column_count(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return 0;
    return sqlite3_column_count(srec->stmt);
}

int indus_sqlite3_stmt_column_type(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return SQLITE_NULL;
    return sqlite3_column_type(srec->stmt, col);
}

size_t indus_sqlite3_stmt_column_int64(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return 0;
    return (size_t)sqlite3_column_int64(srec->stmt, col);
}

int indus_sqlite3_stmt_column_bytes(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return 0;
    return sqlite3_column_bytes(srec->stmt, col);
}

void *indus_sqlite3_stmt_column_text(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return NULL;
    return (void *)sqlite3_column_text(srec->stmt, col);
}

void *indus_sqlite3_stmt_column_blob(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return NULL;
    return (void *)sqlite3_column_blob(srec->stmt, col);
}

void *indus_sqlite3_stmt_column_name(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return NULL;
    return (void *)sqlite3_column_name(srec->stmt, col);
}

void *indus_sqlite3_stmt_column_decltype(void *stmt_ptr, int col) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return NULL;
    return (void *)sqlite3_column_decltype(srec->stmt, col);
}

void *indus_sqlite3_stmt_sql(void *stmt_ptr) {
    struct sqlite3_stmt_record *srec = stmt_ptr;
    if (!srec || !srec->stmt || srec->closed) return NULL;
    return (void *)sqlite3_sql(srec->stmt);
}
