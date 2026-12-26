using System;
using System.Collections.Generic;
using System.Drawing;
using System.Windows.Forms;
using Microsoft.Win32;

namespace QuickSnip
{
    sealed partial class Settings
    {
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        const string Entry = "PersonalTools.QuickSnip";
        static readonly string Command = "\"" + Application.ExecutablePath + "\" --tray";
        static readonly Color Amber = Color.FromArgb(255,199,99);
        bool autoStart;

        static bool LoginEnabled()
        {
            using (var key = Registry.CurrentUser.OpenSubKey(RunKey))
                return key != null && (string)key.GetValue(Entry) == Command;
        }

        void ToggleLogin()
        {
            if (ToolBridge.Smoke) return;
            try
            {
                using (var key = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (LoginEnabled()) key.DeleteValue(Entry,false);
                    else key.SetValue(Entry,Command);
                }
                autoStart = LoginEnabled();
            }
            catch (Exception e) { MessageBox.Show(e.Message,"QuickSnip"); }
        }

        static void ActionCard(TrayPanel p,int x,int y,int width,string title,string glyph,Shortcut slot,Action action)
        {
            bool over = p.Hit(title,x,y,width,72,action);
            p.Box(x,y,width,72,11,over ? TrayPanel.Hover : TrayPanel.Surface);
            p.Symbol(glyph,x+9,y+8,26,TrayPanel.Green);
            p.Text(title,x+40,y+8,width-43,26,13,TrayPanel.Ink,true);
            p.Text(slot.Text,x+14,y+35,width-24,27,15,slot.Error == 0 ? TrayPanel.Accent : Amber,true);
        }

        void PaintTray(TrayPanel p)
        {
            bool waiting = retry.Enabled;
            bool available = shortcuts.Snip.Active != Keys.None && shortcuts.Pin.Active != Keys.None;
            int y = ToolPanel.Header(p,waiting ? available ? "备用键生效" : "正在重试" : "快捷键就绪",
                                     waiting ? Amber : TrayPanel.Green);
            int w = (p.Width-40)/2;
            ActionCard(p,16,y+3,w,"区域截图","\uE722",shortcuts.Snip,CaptureRegion);
            ActionCard(p,24+w,y+3,w,"剪贴板贴图","\uE718",shortcuts.Pin,Paste);
            y += 86;
            if (waiting)
            {
                foreach (string line in new[] {Problem(shortcuts.Snip,keys.Snip),Problem(shortcuts.Pin,keys.Pin)})
                {
                    if (line.Length == 0) continue;
                    p.Text(line.TrimEnd(),18,y,p.Width-36,23,12,Amber);
                    y += 23;
                }
                if (!p.Preview) p.Button("立即重试",p.Width-105,y+2,89,28,RestoreKeys,false);
                p.Text("每 5 秒尝试恢复原按键",18,y,p.Width-114,32,12,TrayPanel.Muted);
                y += 39;
            }
            p.Text("当前贴图",18,y,78,32,13,TrayPanel.Ink);
            p.Text(pins.Count+" 张",p.Preview ? p.Width-117 : 99,y,99,32,13,TrayPanel.Muted,false,p.Preview ? 2 : 0);
            if (!p.Preview)
            {
                Action close = () => { foreach (var pin in new List<Pin>(pins)) pin.Close(); };
                p.Button("关闭全部",p.Width-102,y+2,86,28,pins.Count > 0 ? close : null,false);
                p.Rule(16,y+41,p.Width-32);
                y += 48;
                ToolPanel.Toggle(p,"像素放大镜与取色器",y,magnify.Checked,() => magnify.Checked = !magnify.Checked);
                y += 36;
                ToolPanel.Toggle(p,"开机自启",y,autoStart,ToggleLogin);
                y += 7;
            }
            ToolPanel.Footer(p,y+32,"快捷键与设置");
        }
    }
}
