// T-FLEX CAD 18.0.60 под Wine оставляет GL_NONE у окна после первого
// кадра. Сцена в FBO обновляется, но финальный прямоугольник не виден.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>
#include <stdlib.h>
#include <EGL/egl.h>
#include <GL/gl.h>

typedef __eglMustCastToProperFunctionPointerType Proc;
static int limit_only;
static __typeof__(eglGetProcAddress) *lookup;
static __typeof__(glDrawArrays) *draw_arrays;
static __typeof__(glDrawBuffer) *draw_buffer;
static __typeof__(glGetIntegerv) *get_integer;

__attribute__((constructor)) static void init_egl(void)
{
    // В CAD 17 ограничиваем только размер буферов, вывод кадра штатный.
    limit_only = getenv("TFLEX_GL3_LIMIT_ONLY") != NULL;
    lookup = dlsym(RTLD_NEXT, "eglGetProcAddress");
    if (lookup) {
        draw_arrays = (__typeof__(draw_arrays))lookup("glDrawArrays");
        draw_buffer = (__typeof__(draw_buffer))lookup("glDrawBuffer");
        get_integer = (__typeof__(get_integer))lookup("glGetIntegerv");
    }
}

// CAD 18 выделяет буферы размером с GL_MAX_UNIFORM_BLOCK_SIZE при
// перерисовке. На radeonsi это может быть почти 2 ГиБ на каждый буфер.
// Ограничиваем ответ при выборе размера, сами выделения не обрезаем.
static void query_limit(GLenum key, GLint *value)
{
    get_integer(key, value);
    if (key == GL_MAX_UNIFORM_BLOCK_SIZE && *value > 65536)
        *value = 65536;
}

static void present(GLenum mode, GLint first, GLsizei count)
{
    GLint fbo = -1, buffer = -1, double_buffered = 0;
    if (mode == GL_TRIANGLE_STRIP && first == 0 && count == 4) {
        get_integer(GL_DRAW_FRAMEBUFFER_BINDING, &fbo);
        if (fbo == 0) {
            get_integer(GL_DRAW_BUFFER, &buffer);
            if (buffer == GL_NONE)
                get_integer(GL_DOUBLEBUFFER, &double_buffered);
        }
    }
    if (double_buffered)
        draw_buffer(GL_BACK);
    draw_arrays(mode, first, count);
    if (double_buffered)
        draw_buffer(GL_NONE);
}

// Wine запрашивает функции OpenGL через EGL. Остальные вызовы обслуживает
// системная libEGL, включая прямой поиск её символов загрузчиком.
Proc eglGetProcAddress(const char *name)
{
    if (get_integer && !strcmp(name, "glGetIntegerv"))
        return (Proc)query_limit;
    if (!limit_only && draw_arrays && draw_buffer && get_integer && !strcmp(name, "glDrawArrays"))
        return (Proc)present;
    return lookup ? lookup(name) : NULL;
}
