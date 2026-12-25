// Dictation: say a message instead of typing it. The microphone icon, the recording and the writing are in the helper, because a plugin can't do those. There's no panel.
import { setUp } from "./setup.js";

export default {
  activate(mako) {
    mako.commands.register("set-up", (ctx) => setUp(mako, ctx, "dictation", "Dictation"));

    // The helper runs this with "dictation" as it's about to ask Groq, and reads the key from the answer. So the key stays where Mako keeps it.
    mako.commands.register("groq-key", async (ctx, arg) => {
      const { setting } = await ctx.settings.getSetting({ key: "groq_key" });
      if (arg !== "dictation") return ctx.toast(setting?.text ? "Dictation has a Groq key." : "Dictation has no Groq key.");
      if (setting?.text) await ctx.window.copyText({ text: setting.text });
    });
  },
};
