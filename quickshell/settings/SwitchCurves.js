.pragma library
// niri's easing curves (src/animation/mod.rs), for Settings > Animations.

var names = [
    ["ease-out-cubic", "Ease out"], ["ease-out-quad", "Gentle out"], ["ease-out-expo", "Snappy out"],
    ["ease-in-cubic", "Ease in"], ["ease-in-quad", "Gentle in"], ["ease-in-out-cubic", "In and out"],
    ["linear", "Linear"],
];

function curve(name, x) {
    switch (name) {
    case "linear": return x;
    case "ease-out-quad": return 1 - (1 - x) * (1 - x);
    case "ease-out-expo": return x >= 1 ? 1 : 1 - Math.pow(2, -10 * x);
    case "ease-in-quad": return x * x;
    case "ease-in-cubic": return x * x * x;
    case "ease-in-out-cubic": return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
    default: return 1 - Math.pow(1 - x, 3);           // ease-out-cubic
    }
}
