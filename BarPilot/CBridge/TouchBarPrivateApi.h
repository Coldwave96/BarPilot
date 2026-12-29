
#import <AppKit/AppKit.h>

extern void DFRElementSetControlStripPresenceForIdentifier(NSTouchBarItemIdentifier, BOOL);

extern void DFRSystemModalShowsCloseBoxWhenFrontMost(BOOL);

// The older DFRGetScreenSize always reports the first-generation canvas on some Macs.
typedef struct BarPilotTouchBarDisplay *BarPilotTouchBarDisplayRef;
extern BarPilotTouchBarDisplayRef DFRTouchBarGetMain(void) __attribute__((weak_import));
extern CGSize DFRTouchBarGetScreenSize(BarPilotTouchBarDisplayRef) __attribute__((weak_import));
static inline CGSize BarPilotMainTouchBarSize(void) {
    if (DFRTouchBarGetMain && DFRTouchBarGetScreenSize) {
        BarPilotTouchBarDisplayRef display = DFRTouchBarGetMain();
        if (display) return DFRTouchBarGetScreenSize(display);
    }
    return CGSizeZero;
}

@interface NSTouchBarItem (PrivateMethods)

+ (void)addSystemTrayItem:(NSTouchBarItem *)item;

@end


@interface NSTouchBar (PrivateMethods)

+ (void)presentSystemModalTouchBar:(NSTouchBar *)touchBar placement:(long long)placement systemTrayItemIdentifier:(NSTouchBarItemIdentifier)identifier;
+ (void)presentSystemModalTouchBar:(NSTouchBar *)touchBar systemTrayItemIdentifier:(NSTouchBarItemIdentifier)identifier;
+ (void)minimizeSystemModalTouchBar:(NSTouchBar *)touchBar;

@end

