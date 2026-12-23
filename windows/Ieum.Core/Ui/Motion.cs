namespace Ieum.Core.Ui;

/// <summary>애플식 스프링. damping 1이면 튕기지 않고, response(초)가 작을수록 빠르다. 도중에 목표를 바꿔도 속도가 이어진다.</summary>
public struct Spring(float value, float response = .35f, float damping = 1)
{
    public float Value = value, Target = value, Velocity;
    public readonly bool Settled => Value == Target && Velocity == 0;
    public void Jump(float v) { Value = Target = v; Velocity = 0; }

    public void Step(float dt)
    {
        if (Settled) return;
        double w = Math.Tau / response, x = Value - Target, v = Velocity, e;
        if (damping >= 1)
        {
            e = Math.Exp(-w * dt);
            double b = v + w * x;
            Value = (float)(Target + (x + b * dt) * e);
            Velocity = (float)((b - w * (x + b * dt)) * e);
        }
        else
        {
            double z = damping * w, wd = w * Math.Sqrt(1 - damping * damping), b = (v + z * x) / wd, c = Math.Cos(wd * dt), s = Math.Sin(wd * dt);
            e = Math.Exp(-z * dt);
            double y = x * c + b * s;
            Value = (float)(Target + y * e);
            Velocity = (float)(((b * wd - z * x) * c - (x * wd + z * b) * s) * e);
        }
        if (Math.Abs(Value - Target) < .0008f && Math.Abs(Velocity) < .01f) Jump(Target);
    }
}

static class Ease
{
    /// <summary>from~to초 사이를 0~1로.</summary>
    public static float At(double t, double from, double to) => (float)Math.Clamp((t - from) / (to - from), 0, 1);
    public static float Out(float t) => 1 - (1 - t) * (1 - t) * (1 - t);
    public static float InOut(float t) => t < .5f ? 4 * t * t * t : 1 - MathF.Pow(2 - 2 * t, 3) / 2;
    public static float Out(double t, double from, double to) => Out(At(t, from, to));
    public static float InOut(double t, double from, double to) => InOut(At(t, from, to));
    public static float Mix(float a, float b, float t) => a + (b - a) * t;
}
