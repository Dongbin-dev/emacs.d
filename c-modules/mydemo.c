/* mydemo.c --- a first Emacs dynamic module written in C. */

#include <emacs-module.h>
#include <stdint.h>
#include <string.h>

/* Every Emacs module must define this symbol so Emacs knows the module
   was built against a GPL-compatible license. */
int plugin_is_GPL_compatible;

/* Implementation of the Lisp function `mydemo-hello'.
   Ignores its arguments and returns a string. */
static emacs_value
Fmydemo_hello (emacs_env *env, ptrdiff_t nargs, emacs_value *args, void *data)
{
  (void) nargs; (void) args; (void) data;
  const char *msg = "This is my second C code used in Emacs!";
  return env->make_string (env, msg, (ptrdiff_t) strlen (msg));
}

/* Implementation of `mydemo-add': add two integers, from C. */
static emacs_value
Fmydemo_add (emacs_env *env, ptrdiff_t nargs, emacs_value *args, void *data)
{
  (void) nargs; (void) data;
  intmax_t a = env->extract_integer (env, args[0]);
  if (env->non_local_exit_check (env) != emacs_funcall_exit_return)
    return NULL;
  intmax_t b = env->extract_integer (env, args[1]);
  if (env->non_local_exit_check (env) != emacs_funcall_exit_return)
    return NULL;
  if ((b > 0 && a > INTMAX_MAX - b) || (b < 0 && a < INTMAX_MIN - b))
    {
      emacs_value sym = env->intern (env, "overflow-error");
      const char *msg = "integer overflow in mydemo-add";
      emacs_value err = env->make_string (env, msg, (ptrdiff_t) strlen (msg));
      emacs_value list_fn = env->intern (env, "list");
      emacs_value data_args[] = { err };
      env->non_local_exit_signal (env, sym, env->funcall (env, list_fn, 1, data_args));
      return NULL;
    }
  return env->make_integer (env, a + b);
}

/* Helper: bind NAME in Lisp to the C function FUN (min/max args ARITY). */
static void
bind_function (emacs_env *env, const char *name, emacs_value fun)
{
  emacs_value fset = env->intern (env, "fset");
  emacs_value sym  = env->intern (env, name);
  emacs_value args[] = { sym, fun };
  env->funcall (env, fset, 2, args);
}

/* Entry point: Emacs calls this when the module is loaded. */
int
emacs_module_init (struct emacs_runtime *runtime)
{
  emacs_env *env = runtime->get_environment (runtime);

  bind_function (env, "mydemo-hello",
                 env->make_function (env, 0, 0, Fmydemo_hello,
                                     "Return a greeting string from C.", NULL));
  bind_function (env, "mydemo-add",
                 env->make_function (env, 2, 2, Fmydemo_add,
                                     "Add two integers A and B in C.", NULL));

  /* Signal to Emacs that (provide 'mydemo) so `require' works. */
  emacs_value provide = env->intern (env, "provide");
  emacs_value feature = env->intern (env, "mydemo");
  emacs_value pargs[] = { feature };
  env->funcall (env, provide, 1, pargs);

  return 0;
}
