/* Downloads the speech models that do not come with the program. See host.h. */
#include "host.h"

#include <windows.h>

#include <bcrypt.h>
#include <stdlib.h>
#include <string.h>
#include <winhttp.h>

/* Shared by the program and the thread that downloads; whoever lets go last frees it. */
typedef struct {
    volatile LONG owners;
    volatile LONG stop;
    volatile LONG state;
    volatile LONG64 done;
    size_t size;
    uint8_t *data;
    uint8_t sha256[32];
    wchar_t url[512];
} Fetch;

static SRWLOCK g_lock = SRWLOCK_INIT;
static Fetch *g_fetch;

static void let_go(Fetch *f) {
    if (!f || InterlockedDecrement(&f->owners) != 0) return;
    free(f->data);
    free(f);
}

static bool hex_to_bytes(const uint8_t *text, size_t len, uint8_t out[32]) {
    if (len != 64) return false;
    for (size_t i = 0; i < 64; i++) {
        uint8_t c = text[i];
        uint8_t v = c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : 255;
        if (v == 255) return false;
        out[i / 2] = (uint8_t)(i % 2 ? out[i / 2] | v : v << 4);
    }
    return true;
}

/* Reads the file into f->data. Returns the state to end in. */
static LONG download(Fetch *f) {
    LONG result = DICTULA_FETCH_NO_CONNECTION;
    wchar_t host[256], path[512];
    URL_COMPONENTS parts = {.dwStructSize = sizeof parts, .lpszHostName = host, .dwHostNameLength = 256, .lpszUrlPath = path, .dwUrlPathLength = 512};
    HINTERNET session = NULL, connection = NULL, request = NULL;
    if (!WinHttpCrackUrl(f->url, 0, 0, &parts) || parts.nScheme != INTERNET_SCHEME_HTTPS) return DICTULA_FETCH_WRONG_FILE;
    session = WinHttpOpen(L"CountDictula", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (session) {
        WinHttpSetTimeouts(session, 10000, 10000, 15000, 15000);
        connection = WinHttpConnect(session, host, parts.nPort, 0);
    }
    if (connection) request = WinHttpOpenRequest(connection, L"GET", path, NULL, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
    if (request && WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) && WinHttpReceiveResponse(request, NULL)) {
        DWORD status = 0, bytes = sizeof status;
        WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX, &status, &bytes, WINHTTP_NO_HEADER_INDEX);
        ULONGLONG shown = 0;
        size_t done = 0;
        uint8_t extra;
        while (status == 200 && !f->stop) {
            /* One byte more than expected means that it is another file. */
            size_t room = f->size - done;
            DWORD got = 0;
            if (!WinHttpReadData(request, room ? f->data + done : &extra, room > 65536 ? 65536 : room ? (DWORD)room : 1, &got)) break;
            if (got == 0 || room == 0) {
                result = got == 0 && room == 0 ? DICTULA_FETCH_READY : got == 0 ? DICTULA_FETCH_NO_CONNECTION : DICTULA_FETCH_WRONG_FILE;
                break;
            }
            done += got;
            InterlockedExchange64(&f->done, (LONG64)done);
            if (GetTickCount64() - shown > 60) {
                shown = GetTickCount64();
                dictula_ui_wake();
            }
        }
        if (status != 200) result = DICTULA_FETCH_WRONG_FILE;
    }
    if (request) WinHttpCloseHandle(request);
    if (connection) WinHttpCloseHandle(connection);
    if (session) WinHttpCloseHandle(session);
    if (result == DICTULA_FETCH_READY) {
        uint8_t is[32];
        if (BCryptHash(BCRYPT_SHA256_ALG_HANDLE, NULL, 0, f->data, (ULONG)f->size, is, sizeof is) != 0 || memcmp(is, f->sha256, sizeof is) != 0) result = DICTULA_FETCH_WRONG_FILE;
    }
    return result;
}

static DWORD WINAPI fetch_thread(void *arg) {
    Fetch *f = arg;
    InterlockedExchange(&f->state, download(f));
    if (!f->stop) dictula_ui_wake();
    let_go(f);
    return 0;
}

void dictula_fetch_stop(void) {
    AcquireSRWLockExclusive(&g_lock);
    Fetch *f = g_fetch;
    g_fetch = NULL;
    ReleaseSRWLockExclusive(&g_lock);
    if (f) InterlockedExchange(&f->stop, 1);
    let_go(f);
}

void dictula_fetch_start(const uint8_t *url, size_t url_len, uint64_t size, const uint8_t *sha256, size_t sha256_len) {
    dictula_fetch_stop();
    Fetch *f = calloc(1, sizeof *f);
    if (!f) return;
    f->owners = 1;
    f->size = (size_t)size;
    f->state = DICTULA_FETCH_WRONG_FILE;
    int n = MultiByteToWideChar(CP_UTF8, 0, (const char *)url, (int)url_len, f->url, 511);
    if (n > 0 && size > 0 && size < 512u << 20 && hex_to_bytes(sha256, sha256_len, f->sha256)) f->data = malloc(f->size);
    if (f->data) {
        f->state = DICTULA_FETCH_RUNNING;
        f->owners = 2;
        HANDLE thread = CreateThread(NULL, 0, fetch_thread, f, 0, NULL);
        if (thread) {
            CloseHandle(thread);
        } else {
            f->state = DICTULA_FETCH_NO_CONNECTION;
            f->owners = 1;
        }
    }
    AcquireSRWLockExclusive(&g_lock);
    g_fetch = f;
    ReleaseSRWLockExclusive(&g_lock);
}

uint32_t dictula_fetch_state(void) {
    AcquireSRWLockShared(&g_lock);
    uint32_t state = g_fetch ? (uint32_t)g_fetch->state : DICTULA_FETCH_NONE;
    ReleaseSRWLockShared(&g_lock);
    return state;
}

uint64_t dictula_fetch_done(void) {
    AcquireSRWLockShared(&g_lock);
    uint64_t done = g_fetch ? (uint64_t)g_fetch->done : 0;
    ReleaseSRWLockShared(&g_lock);
    return done;
}

size_t dictula_fetch_take(uint8_t *out, size_t cap) {
    AcquireSRWLockExclusive(&g_lock);
    Fetch *f = g_fetch;
    size_t size = f && f->state == DICTULA_FETCH_READY && f->size <= cap ? f->size : 0;
    if (size) g_fetch = NULL;
    ReleaseSRWLockExclusive(&g_lock);
    if (!size) return 0;
    memcpy(out, f->data, size);
    let_go(f);
    return size;
}
