/// Global reduce-motion switch. Defaults to animated. Flipping it to `true`
/// makes the small looping animations (the LIVE pulse dot, the skeleton
/// shimmer) render a static frame instead of starting a repeating controller.
///
/// Two real uses: (1) an Africa-first / accessibility "reduce motion" hook for
/// later wiring to the OS setting, and (2) deterministic golden rendering
/// (an infinite animation otherwise leaves a pending timer and can't be
/// captured to a stable image).
bool zukaReduceMotion = false;
