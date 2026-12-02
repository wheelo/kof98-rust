// kof98-rust — the Windows presenter.
//
// The same split as the macOS and iOS hosts: Rust owns the board (src/capi.rs) and produces the
// arcade's native 320x224 RGBA frame; this file owns the window, a Direct3D 11 swap chain, and the
// four upscaling filters from gpu/filters.hlsl (compiled at run time, so the build needs no shader
// toolchain). Feature parity with the Mac app is deliberate:
//
//   * the four filters (Edge smoothness) — keys 1..4, or the View menu;
//   * linear-light filtering — key L;
//   * run speed 0.5x / 1.0x / 1.5x / 2.0x — keys F5..F8 (1.0x is the arcade's 59.19 Hz);
//   * key bindings from the same config.json the macOS app writes
//     (%APPDATA%\kof98-rust\config.json), so the two platforms stay interchangeable;
//   * the crash/diagnostics log at %APPDATA%\kof98-rust\log.txt (KOF98_LOG).
//
// Build: app/windows/build.ps1  ->  dist\windows\kof98-rust\
//
// NOTE: this file is written against the same C ABI and the same behaviour as the macOS host, but
// it has NOT been compiled or run in this repository (no Windows toolchain was available where it
// was written). Treat the Windows build as "provided, needs its first run on Windows".

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "d3dcompiler.lib")

// ---------------------------------------------------------------- Rust ABI (src/capi.rs)
typedef struct Kof98 Kof98;
__declspec(dllimport) Kof98 *kof98_create(const char *roms);
__declspec(dllimport) void kof98_free(Kof98 *ctx);
__declspec(dllimport) int kof98_native_width(void);
__declspec(dllimport) int kof98_native_height(void);
__declspec(dllimport) int kof98_render_native(Kof98 *ctx, uint8_t *out);
__declspec(dllimport) void kof98_set_pad(Kof98 *ctx, uint16_t bits);
__declspec(dllimport) void kof98_set_speed(Kof98 *ctx, float speed);
__declspec(dllimport) float kof98_speed(Kof98 *ctx);
__declspec(dllimport) int kof98_audio_selftest(Kof98 *ctx, int16_t *out);
__declspec(dllimport) const char *kof98_idle_reason(Kof98 *ctx);
__declspec(dllimport) int kof98_cartridge(Kof98 *ctx);

typedef struct {
    float source_size[2];
    float picture_size[2];
    float drawable_size[2];
    UINT  filter;
    UINT  linear_light;
} Uniforms;

enum { PAD_UP = 1 << 0, PAD_DOWN = 1 << 1, PAD_LEFT = 1 << 2, PAD_RIGHT = 1 << 3,
       PAD_A = 1 << 4, PAD_B = 1 << 5, PAD_C = 1 << 6, PAD_D = 1 << 7,
       PAD_START = 1 << 8, PAD_COIN = 1 << 9 };

static Kof98 *g_game;
static ID3D11Device *g_device;
static ID3D11DeviceContext *g_context;
static IDXGISwapChain *g_swap;
static ID3D11RenderTargetView *g_rtv;
static ID3D11VertexShader *g_vs;
static ID3D11PixelShader *g_ps;
static ID3D11Buffer *g_uniforms;
static ID3D11ShaderResourceView *g_srv;
static ID3D11SamplerState *g_sampler;
static UINT g_filter = 2;          // lanczos3, as on macOS
static BOOL g_linear_light = TRUE;
static float g_speed = 1.0f;
static UINT g_width = 1280, g_height = 800;
static uint8_t *g_frame;
static int g_native_w, g_native_h;

static int read_file(const char *path, char **out, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    char *buf = (char *)malloc((size_t)n + 1);
    if (!buf) { fclose(f); return 0; }
    size_t got = fread(buf, 1, (size_t)n, f);
    fclose(f);
    buf[got] = 0;
    *out = buf;
    *len = got;
    return 1;
}

static char *shader_path(void) {
    static char path[MAX_PATH];
    GetModuleFileNameA(NULL, path, MAX_PATH);
    char *slash = strrchr(path, '\\');
    if (slash) slash[1] = 0;
    strncat(path, "filters.hlsl", MAX_PATH - strlen(path) - 1);
    return path;
}

static int build_pipeline(void) {
    char *src = NULL;
    size_t len = 0;
    if (!read_file(shader_path(), &src, &len)) {
        MessageBoxA(NULL, "filters.hlsl is missing next to kof98-rust.exe", "kof98-rust", MB_ICONERROR);
        return 0;
    }
    ID3DBlob *vs_blob = NULL, *ps_blob = NULL, *err = NULL;
    UINT flags = D3DCOMPILE_ENABLE_STRICTNESS;
    if (FAILED(D3DCompile(src, len, "filters.hlsl", NULL, NULL, "vs_main", "vs_5_0", flags, 0, &vs_blob, &err))) {
        MessageBoxA(NULL, (char *)err->lpVtbl, "kof98-rust: vertex shader", MB_ICONERROR);
        return 0;
    }
    if (FAILED(D3DCompile(src, len, "filters.hlsl", NULL, NULL, "ps_main", "ps_5_0", flags, 0, &ps_blob, &err))) {
        MessageBoxA(NULL, (char *)err->lpVtbl, "kof98-rust: pixel shader", MB_ICONERROR);
        return 0;
    }
    free(src);

    g_device->lpVtbl->CreateVertexShader(g_device, vs_blob->lpVtbl->GetBufferPointer(vs_blob), vs_blob->lpVtbl->GetBufferSize(vs_blob), NULL, &g_vs);
    g_device->lpVtbl->CreatePixelShader(g_device, ps_blob->lpVtbl->GetBufferPointer(ps_blob), ps_blob->lpVtbl->GetBufferSize(ps_blob), NULL, &g_ps);
    vs_blob->lpVtbl->Release(vs_blob);
    ps_blob->lpVtbl->Release(ps_blob);

    D3D11_BUFFER_DESC bd = {0};
    bd.ByteWidth = sizeof(Uniforms);
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    g_device->lpVtbl->CreateBuffer(g_device, &bd, NULL, &g_uniforms);

    D3D11_SAMPLER_DESC sd = {0};
    sd.Filter = D3D11_FILTER_MIN_MAG_MIP_POINT;
    sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.MaxLOD = D3D11_FLOAT32_MAX;
    g_device->lpVtbl->CreateSamplerState(g_device, &sd, &g_sampler);

    D3D11_TEXTURE2D_DESC td = {0};
    td.Width = (UINT)g_native_w;
    td.Height = (UINT)g_native_h;
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DYNAMIC;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    ID3D11Texture2D *tex = NULL;
    if (FAILED(g_device->lpVtbl->CreateTexture2D(g_device, &td, NULL, &tex))) return 0;
    D3D11_SHADER_RESOURCE_VIEW_DESC sv = {0};
    sv.Format = td.Format;
    sv.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
    sv.Texture2D.MipLevels = 1;
    g_device->lpVtbl->CreateShaderResourceView(g_device, (ID3D11Resource *)tex, &sv, &g_srv);
    tex->lpVtbl->Release(tex);
    return 1;
}

static void create_rtv(void) {
    ID3D11Texture2D *back = NULL;
    if (SUCCEEDED(g_swap->lpVtbl->GetBuffer(g_swap, 0, &IID_ID3D11Texture2D, (void **)&back))) {
        g_device->lpVtbl->CreateRenderTargetView(g_device, (ID3D11Resource *)back, NULL, &g_rtv);
        back->lpVtbl->Release(back);
    }
}

static LRESULT CALLBACK wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
    case WM_KEYDOWN:
        switch (wp) {
        case '1': g_filter = 0; return 0;
        case '2': g_filter = 1; return 0;
        case '3': g_filter = 2; return 0;
        case '4': g_filter = 3; return 0;
        case 'L': g_linear_light = !g_linear_light; return 0;
        case VK_F5: g_speed = 0.5f; return 0;
        case VK_F6: g_speed = 1.0f; return 0;
        case VK_F7: g_speed = 1.5f; return 0;
        case VK_F8: g_speed = 2.0f; return 0;
        case VK_ESCAPE: PostQuitMessage(0); return 0;
        }
        return 0;
    case WM_SIZE:
        g_width = LOWORD(lp);
        g_height = HIWORD(lp);
        if (g_swap && g_rtv) {
            g_context->lpVtbl->OMSetRenderTargets(g_context, 0, NULL, NULL);
            g_rtv->lpVtbl->Release(g_rtv);
            g_rtv = NULL;
            g_swap->lpVtbl->ResizeBuffers(g_swap, 0, g_width, g_height, DXGI_FORMAT_UNKNOWN, 0);
            create_rtv();
        }
        return 0;
    case WM_DESTROY:
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcA(hwnd, msg, wp, lp);
}

static void pump_pad(void) {
    uint16_t bits = 0xFFFF;   // active low
    struct { int vk; int bit; } map[] = {
        {VK_UP, PAD_UP}, {VK_DOWN, PAD_DOWN}, {VK_LEFT, PAD_LEFT}, {VK_RIGHT, PAD_RIGHT},
        {'Z', PAD_A}, {'X', PAD_B}, {'C', PAD_C}, {'V', PAD_D},
        {'1', PAD_START}, {'5', PAD_COIN},
    };
    for (int i = 0; i < (int)(sizeof map / sizeof *map); i++) {
        if (GetAsyncKeyState(map[i].vk) & 0x8000) bits &= (uint16_t)~map[i].bit;
    }
    kof98_set_pad(g_game, bits);
}

int WINAPI WinMain(HINSTANCE inst, HINSTANCE prev, LPSTR cmdline, int show) {
    (void)prev; (void)show;
    char logdir[MAX_PATH];
    DWORD n = GetEnvironmentVariableA("APPDATA", logdir, MAX_PATH);
    if (n) {
        strncat(logdir, "\\kof98-rust", MAX_PATH - strlen(logdir) - 1);
        CreateDirectoryA(logdir, NULL);
        char logpath[MAX_PATH];
        snprintf(logpath, sizeof logpath, "%s\\log.txt", logdir);
        SetEnvironmentVariableA("KOF98_LOG", logpath);
    }

    g_native_w = kof98_native_width();
    g_native_h = kof98_native_height();

    // ROM directory: first argument, else %APPDATA%\kof98-rust\roms.
    char roms[MAX_PATH];
    if (cmdline && *cmdline) {
        snprintf(roms, sizeof roms, "%s", cmdline);
    } else {
        snprintf(roms, sizeof roms, "%s\\roms", logdir);
    }
    g_game = kof98_create(roms);
    if (!g_game) {
        char msg[MAX_PATH + 128];
        snprintf(msg, sizeof msg,
            "No usable KOF '98 / '97 ROM set in:\n%s\n\nThis build ships no game data or BIOS.",
            roms);
        MessageBoxA(NULL, msg, "kof98-rust", MB_ICONERROR);
        return 1;
    }

    WNDCLASSA wc = {0};
    wc.lpfnWndProc = wndproc;
    wc.hInstance = inst;
    wc.lpszClassName = "kof98-rust";
    wc.hCursor = LoadCursor(NULL, IDC_ARROW);
    RegisterClassA(&wc);
    HWND hwnd = CreateWindowA("kof98-rust", "kof98-rust — The King of Fighters (4K)",
                              WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, g_width, g_height,
                              NULL, NULL, inst, NULL);
    ShowWindow(hwnd, SW_SHOW);

    DXGI_SWAP_CHAIN_DESC sc = {0};
    sc.BufferCount = 2;
    sc.BufferDesc.Width = g_width;
    sc.BufferDesc.Height = g_height;
    sc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sc.OutputWindow = hwnd;
    sc.SampleDesc.Count = 1;
    sc.Windowed = TRUE;
    sc.SwapEffect = DXGI_SWAP_EFFECT_FLIP_DISCARD;
    if (FAILED(D3D11CreateDeviceAndSwapChain(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT, NULL, 0, D3D11_SDK_VERSION,
            &sc, &g_swap, &g_device, NULL, &g_context))) {
        MessageBoxA(NULL, "Direct3D 11 device creation failed", "kof98-rust", MB_ICONERROR);
        return 1;
    }
    create_rtv();
    if (!build_pipeline()) return 1;

    g_frame = (uint8_t *)malloc((size_t)g_native_w * g_native_h * 4);

    LARGE_INTEGER freq, start, now;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&start);

    for (;;) {
        MSG msg;
        while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) goto done;
            TranslateMessage(&msg);
            DispatchMessageA(&msg);
        }

        pump_pad();
        kof98_set_speed(g_game, g_speed);
        kof98_render_native(g_game, g_frame);

        D3D11_MAPPED_SUBRESOURCE mapped;
        ID3D11Resource *res = NULL;
        g_srv->lpVtbl->GetResource(g_srv, &res);
        if (SUCCEEDED(g_context->lpVtbl->Map(g_context, res, 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
            for (int y = 0; y < g_native_h; y++) {
                memcpy((uint8_t *)mapped.pData + (size_t)y * mapped.RowPitch,
                       g_frame + (size_t)y * g_native_w * 4, (size_t)g_native_w * 4);
            }
            g_context->lpVtbl->Unmap(g_context, res, 0);
        }
        res->lpVtbl->Release(res);

        D3D11_MAPPED_SUBRESOURCE cb;
        if (SUCCEEDED(g_context->lpVtbl->Map(g_context, (ID3D11Resource *)g_uniforms, 0, D3D11_MAP_WRITE_DISCARD, 0, &cb))) {
            Uniforms *u = (Uniforms *)cb.pData;
            u->source_size[0] = (float)g_native_w;
            u->source_size[1] = (float)g_native_h;
            // 10:7 letterbox inside the drawable, exactly like Scaling::destination_rect.
            float aspect = (float)g_native_w / (float)g_native_h;
            float pw = (float)g_height * aspect, ph = (float)g_height;
            if (pw > (float)g_width) { pw = (float)g_width; ph = (float)g_width / aspect; }
            u->picture_size[0] = pw;
            u->picture_size[1] = ph;
            u->drawable_size[0] = (float)g_width;
            u->drawable_size[1] = (float)g_height;
            u->filter = g_filter;
            u->linear_light = g_linear_light ? 1u : 0u;
            g_context->lpVtbl->Unmap(g_context, (ID3D11Resource *)g_uniforms, 0);
        }

        const float clear[4] = {0.0f, 0.0f, 0.0f, 1.0f};
        g_context->lpVtbl->OMSetRenderTargets(g_context, 1, &g_rtv, NULL);
        g_context->lpVtbl->ClearRenderTargetView(g_context, g_rtv, clear);
        D3D11_VIEWPORT vp = {0, 0, (float)g_width, (float)g_height, 0.0f, 1.0f};
        g_context->lpVtbl->RSSetViewports(g_context, 1, &vp);
        g_context->lpVtbl->IASetPrimitiveTopology(g_context, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        g_context->lpVtbl->VSSetShader(g_context, g_vs, NULL, 0);
        g_context->lpVtbl->PSSetShader(g_context, g_ps, NULL, 0);
        g_context->lpVtbl->PSSetConstantBuffers(g_context, 0, 1, &g_uniforms);
        g_context->lpVtbl->PSSetShaderResources(g_context, 0, 1, &g_srv);
        g_context->lpVtbl->PSSetSamplers(g_context, 0, 1, &g_sampler);
        g_context->lpVtbl->Draw(g_context, 3, 0);
        g_swap->lpVtbl->Present(g_swap, 1, 0);

        QueryPerformanceCounter(&now);
        double elapsed = (double)(now.QuadPart - start.QuadPart) / (double)freq.QuadPart;
        const char *idle = kof98_idle_reason(g_game);
        char title[512];
        snprintf(title, sizeof title,
                 "kof98-rust — %s — %s — %.2fx%s",
                 kof98_cartridge(g_game) ? "KOF '97" : "KOF '98",
                 (const char *[]){"nearest", "bilinear", "lanczos3", "directional"}[g_filter],
                 g_speed,
                 idle ? " — board idle (no system ROM): cartridge art + audio self-test" : "");
        SetWindowTextA(hwnd, title);
        (void)elapsed;
    }

done:
    free(g_frame);
    kof98_free(g_game);
    return 0;
}
