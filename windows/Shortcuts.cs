using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace QuickSnip
{
    // Keep ownership independent of the settings form's visibility, DPI changes
    // and window recreation. Windows queues WM_HOTKEY to this message window.
    sealed class ShortcutWindow : NativeWindow, IDisposable
    {
        [DllImport("user32.dll", SetLastError = true)]
        static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
        [DllImport("user32.dll", SetLastError = true)]
        static extern bool UnregisterHotKey(IntPtr hwnd, int id);

        readonly Action<bool> trigger;
        internal readonly Shortcut Snip, Pin;

        internal ShortcutWindow(Action<bool> trigger, bool smoke)
        {
            this.trigger = trigger;
            CreateHandle(new CreateParams { Parent = (IntPtr)(-3) }); // HWND_MESSAGE
            Func<int,Keys,int> bind = Bind;
            Action<int> unbind = id => UnregisterHotKey(Handle,id);
            if (smoke)
            {
                bind = (id,key) => 0;
                unbind = id => {};
            }
            Snip = new Shortcut(1, Keys.F1, bind, unbind);
            Pin = new Shortcut(3, Keys.F3, bind, unbind);
        }

        int Bind(int id,Keys shortcut)
        {
            uint mods = 0x4000; // MOD_NOREPEAT
            if ((shortcut & Keys.Alt) != 0) mods |= 1;
            if ((shortcut & Keys.Control) != 0) mods |= 2;
            if ((shortcut & Keys.Shift) != 0) mods |= 4;
            if (RegisterHotKey(Handle,id,mods,(uint)(shortcut & Keys.KeyCode))) return 0;
            int error = Marshal.GetLastWin32Error();
            return error == 0 ? -1 : error;
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg != 0x0312) { base.WndProc(ref message); return; }
            int id = message.WParam.ToInt32();
            if (Snip.Owns(id)) trigger(true);
            else if (Pin.Owns(id)) trigger(false);
        }

        public void Dispose()
        {
            Snip.Release();
            Pin.Release();
            DestroyHandle();
        }

        internal static bool Test()
        {
            string events = "";
            using (var window = new ShortcutWindow(capture => events += capture ? "C" : "P", true))
            {
                window.Snip.Restore(Keys.F1,Keys.F3);
                window.Pin.Restore(Keys.F3,Keys.F1);
                foreach (int id in new [] { 1, 2, 3, 4 })
                {
                    var message = Message.Create(window.Handle,0x0312,(IntPtr)id,IntPtr.Zero);
                    window.WndProc(ref message);
                }
            }
            return events == "CP";
        }
    }

    sealed class Shortcut
    {
        const int InUse = 1409;
        readonly int first;
        readonly Keys function;
        readonly Func<int,Keys,int> bind;
        readonly Action<int> unbind;
        int id;
        internal Keys Active { get; private set; }
        internal int Error { get; private set; }
        internal string Text { get { return Active == Keys.None ? "未绑定" : HotKeys.Describe(Active); } }
        internal bool Owns(int candidate) { return id != 0 && id == candidate; }

        internal Shortcut(int first,Keys function,Func<int,Keys,int> bind,Action<int> unbind)
        {
            this.first = first;
            this.function = function;
            this.bind = bind;
            this.unbind = unbind;
        }

        // Register first. A rejected edit must leave the previous binding intact.
        internal int TrySet(Keys key)
        {
            if (Active == key) return 0;
            int next = id == first ? first+1 : first;
            int error = bind(next,key);
            if (error != 0) return error;
            Release();
            id = next;
            Active = key;
            return 0;
        }

        internal void Restore(Keys preferred,Keys other)
        {
            Error = TrySet(preferred);
            if (Error != InUse || Active != Keys.None) return;
            foreach (var mods in new[] { Keys.Control | Keys.Alt, Keys.Control | Keys.Shift })
            {
                var fallback = mods | function;
                if (fallback != other && fallback != preferred && TrySet(fallback) == 0) break;
            }
        }

        internal void Release()
        {
            if (id != 0) unbind(id);
            id = 0;
            Active = Keys.None;
        }

        internal static string Reason(int error)
        {
            return error == InUse ? "已被占用" : "注册失败（" + error + "）";
        }

        // Exercise a transient conflict, independent slots, failed edits,
        // retries and default restoration without stealing any real hotkeys.
        internal static bool Test()
        {
            var held = new Dictionary<int,Keys>();
            held[99] = Keys.F1;
            Func<int,Keys,int> bind = (id,key) => {
                if (key == Keys.F12) return 87;
                if (held.ContainsValue(key)) return InUse;
                held.Add(id,key);
                return 0;
            };
            var a = new Shortcut(1,Keys.F1,bind,id => held.Remove(id));
            var b = new Shortcut(3,Keys.F3,bind,id => held.Remove(id));
            var alt = Keys.Control | Keys.Alt | Keys.F1;
            a.Restore(Keys.F1,alt);
            b.Restore(alt,Keys.F1);
            if (a.Active != (Keys.Control | Keys.Shift | Keys.F1) || b.Active != alt || a.Error != InUse) return false;
            held.Remove(99);
            a.Restore(Keys.F1,alt);
            if (a.Active != Keys.F1 || a.Error != 0 || !a.Owns(2) || a.Owns(1)) return false;
            if (a.TrySet(alt) != InUse || a.TrySet(Keys.F12) != 87 || a.Active != Keys.F1) return false;
            if (a.TrySet(Keys.F1) != 0 || held.Count != 2) return false;
            a.Release(); b.Release();
            return held.Count == 0;
        }
    }
}
