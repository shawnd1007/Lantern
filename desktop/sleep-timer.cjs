const MINUTES = new Set([15, 30, 60, 90, 120]);

class SleepTimer {
  constructor(onElapsed, clock = { now: Date.now, schedule: setTimeout, clear: clearTimeout }) {
    this.onElapsed = onElapsed;
    this.clock = clock;
    this.cancel();
  }

  set(input) {
    const option = input?.option;
    if (option !== "off" && option !== "end" && !MINUTES.has(option)) return this.status();
    this.cancel();
    if (option === "off") return this.status();
    const action = input?.action === "sleep-displays" ? "sleep-displays" : "close";
    this.plan = { option, action };
    if (typeof option === "number") {
      const milliseconds = option * 60 * 1000;
      this.plan.deadline = this.clock.now() + milliseconds;
      this.timer = this.clock.schedule(() => this.finish(), milliseconds);
    }
    return this.status();
  }

  status() {
    return { ...this.plan };
  }

  endVideo() {
    if (this.plan.option === "end") this.finish();
  }

  finish() {
    if (this.plan.option === "off") return;
    const { action } = this.plan;
    this.cancel();
    this.onElapsed(action);
  }

  cancel() {
    if (this.timer !== undefined) this.clock.clear(this.timer);
    this.timer = undefined;
    this.plan = { option: "off" };
  }
}

module.exports = { SleepTimer };
