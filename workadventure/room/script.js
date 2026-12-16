// Generated from workadventure/g07.m4 and SUASecLab/maps. Edit the template.
// Campus routing follows script_snippets/templates/hacking.m4.
const campus = "";

WA.onInit().then(() => {
    if (WA.player.tags.includes("exam")) {
        WA.controls.disablePlayerProximityMeeting();
        console.log("Exam mode: disabling proximity meeting");
    }
    setup();
});

function setup() {
    // Only the local G07 map can opt into this machine's single-user viewer.
    const local = !campus && WA.room.mapURL === "http://maps.workadventure.localhost/g07/map.tmj";
    const viewerURL = "http://127.0.0.1:6087/vnc.html?autoconnect=1&resize=scale&reconnect=1";
    let current;
    const close = panel => panel.close().catch(() => {});

    function leave() {
        if (!current) return;
        current.abort.abort();
        current.action?.remove();
        current.panels.forEach(close);
        current = undefined;
    }

    function enter(number) {
        leave();
        const seat = current = {number, panels: [], abort: new AbortController()};
        const prompt = message => {
            seat.action = WA.ui.displayActionMessage({
        message: message,
        callback: connect
    });
        };
        async function connect() {
            if (current !== seat || seat.busy || (!local && seat.panels.length)) return;
            seat.action?.remove();
            seat.action = undefined;
            const guest = WA.player.tags.includes("hacking-guest");
            if (!local && (!campus || (!guest && !WA.player.tags.includes("hacking")))) {
                WA.chat.sendChatMessage(!campus
                    ? "This G07 room is in preview mode. Campus access is not configured."
                    : "This workstation requires a course or guest account.", "G07");
                return;
            }
            seat.busy = true;
            try {
                if (local) {
                    await Promise.all(seat.panels.splice(0).map(close));
                    if (current !== seat) return;
                    const panel = await WA.nav.openCoWebSite(viewerURL, false, "fullscreen", 80);
                    if (current !== seat) return close(panel);
                    seat.panels.push(panel);
                    prompt("Press SPACE to reopen Kali");
                    return;
                }
                const origin = new URL(campus);
                const token = WA.player.userRoomToken;
                const machine = guest ? "kali-test-" + (number + 9) : WA.player.id;
                if (origin.protocol !== "https:" || !token || machine == null) throw Error();
                const auth = new URL("/extensions/getNoVNCPassword/", origin);
                auth.searchParams.set("token", token);
                const reply = await fetch(auth, {
                    cache: "no-store", redirect: "error", signal: seat.abort.signal,
                    referrerPolicy: "no-referrer"
                });
                if (!reply.ok) throw Error();
                const password = (await reply.text()).trim();
                if (!password) throw Error();
                const viewer = new URL("/websockify/index.html", origin);
                viewer.search = new URLSearchParams({path: machine, password, service: "noVNC", token});
                const score = new URL("/ctf/", origin);
                score.searchParams.set("token", token);
                for (const url of guest ? [viewer] : [score, viewer]) {
                    if (current !== seat) return;
                    const panel = await WA.nav.openCoWebSite(url.href, false, "fullscreen");
                    if (current !== seat) return close(panel);
                    seat.panels.push(panel);
                }
            } catch {
                if (current !== seat) return;
                seat.panels.splice(0).forEach(close);
                prompt("Workstation unavailable. Press SPACE to retry.");
            } finally {
                seat.busy = false;
            }
        }
        prompt("G07 desk " + number + " · Press SPACE for " + (local ? "Kali" : campus ? "your workstation" : "room information"));
    }

    WA.room.onEnterLayer("user-1").subscribe(() => { enter(1);
});
    WA.room.onLeaveLayer("user-1").subscribe(() => {if (current?.number === 1) leave();
});
    WA.room.onEnterLayer("user-2").subscribe(() => { enter(2);
});
    WA.room.onLeaveLayer("user-2").subscribe(() => {if (current?.number === 2) leave();
});
    WA.room.onEnterLayer("user-3").subscribe(() => { enter(3);
});
    WA.room.onLeaveLayer("user-3").subscribe(() => {if (current?.number === 3) leave();
});
    WA.room.onEnterLayer("user-4").subscribe(() => { enter(4);
});
    WA.room.onLeaveLayer("user-4").subscribe(() => {if (current?.number === 4) leave();
});
    WA.room.onEnterLayer("user-5").subscribe(() => { enter(5);
});
    WA.room.onLeaveLayer("user-5").subscribe(() => {if (current?.number === 5) leave();
});
    WA.room.onEnterLayer("user-6").subscribe(() => { enter(6);
});
    WA.room.onLeaveLayer("user-6").subscribe(() => {if (current?.number === 6) leave();
});
    WA.room.onEnterLayer("user-7").subscribe(() => { enter(7);
});
    WA.room.onLeaveLayer("user-7").subscribe(() => {if (current?.number === 7) leave();
});
    WA.room.onEnterLayer("user-8").subscribe(() => { enter(8);
});
    WA.room.onLeaveLayer("user-8").subscribe(() => {if (current?.number === 8) leave();
});
    WA.room.onEnterLayer("user-9").subscribe(() => { enter(9);
});
    WA.room.onLeaveLayer("user-9").subscribe(() => {if (current?.number === 9) leave();
});
    WA.room.onEnterLayer("user-10").subscribe(() => { enter(10);
});
    WA.room.onLeaveLayer("user-10").subscribe(() => {if (current?.number === 10) leave();
});
    WA.room.onEnterLayer("user-11").subscribe(() => { enter(11);
});
    WA.room.onLeaveLayer("user-11").subscribe(() => {if (current?.number === 11) leave();
});
    WA.room.onEnterLayer("user-12").subscribe(() => { enter(12);
});
    WA.room.onLeaveLayer("user-12").subscribe(() => {if (current?.number === 12) leave();
});
    WA.room.onEnterLayer("user-13").subscribe(() => { enter(13);
});
    WA.room.onLeaveLayer("user-13").subscribe(() => {if (current?.number === 13) leave();
});
    WA.room.onEnterLayer("user-14").subscribe(() => { enter(14);
});
    WA.room.onLeaveLayer("user-14").subscribe(() => {if (current?.number === 14) leave();
});
    WA.room.onEnterLayer("user-15").subscribe(() => { enter(15);
});
    WA.room.onLeaveLayer("user-15").subscribe(() => {if (current?.number === 15) leave();
});
    WA.room.onEnterLayer("user-16").subscribe(() => { enter(16);
});
    WA.room.onLeaveLayer("user-16").subscribe(() => {if (current?.number === 16) leave();
});
    WA.room.onEnterLayer("user-17").subscribe(() => { enter(17);
});
    WA.room.onLeaveLayer("user-17").subscribe(() => {if (current?.number === 17) leave();
});
    WA.room.onEnterLayer("user-18").subscribe(() => { enter(18);
});
    WA.room.onLeaveLayer("user-18").subscribe(() => {if (current?.number === 18) leave();
});
    WA.room.onEnterLayer("user-19").subscribe(() => { enter(19);
});
    WA.room.onLeaveLayer("user-19").subscribe(() => {if (current?.number === 19) leave();
});
    WA.room.onEnterLayer("user-20").subscribe(() => { enter(20);
});
    WA.room.onLeaveLayer("user-20").subscribe(() => {if (current?.number === 20) leave();
});
    WA.room.onEnterLayer("user-21").subscribe(() => { enter(21);
});
    WA.room.onLeaveLayer("user-21").subscribe(() => {if (current?.number === 21) leave();
});

}
