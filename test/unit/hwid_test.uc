import { test, assertEq, run } from "../harness.uc";
import { hwidSource, deviceHwid } from "../../src/runtime/hwid.uc";

const DT = "/sys/firmware/devicetree/base/serial-number";
const DMI = "/sys/class/dmi/id/";
const NETDIR = "/sys/class/net";
const PHYDIR = "/sys/class/ieee80211";
const NET = NETDIR + "/";
const PHY = PHYDIR + "/";

function io(files, dirs) {
	let hashed = [];
	return {
		hashed: hashed,
		readfile: function(path) { return files[path]; },
		lsdir: function(path) { return (dirs || {})[path]; },
		sha256: function(text) { push(hashed, text); return "ab" + substr("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", 2); },
	};
}

function nic(files, name, address, assign) {
	files[NET + name + "/address"] = address;
	files[NET + name + "/addr_assign_type"] = assign + "\n";
	return files;
}

test("devicetree serial wins and loses its trailing NUL", function() {
	assertEq(hwidSource(io({ [DT]: "7b4e1234abcd9686\x00", "/proc/cpuinfo": "Serial\t\t: 1111222233334444\n" })), "7b4e1234abcd9686");
});

test("cpuinfo Serial is the fallback for kernels without the DT node", function() {
	assertEq(hwidSource(io({ "/proc/cpuinfo": "processor\t: 0\nSerial\t\t: 7b4e1234abcd9686\nModel\t: x\n" })), "7b4e1234abcd9686");
});

test("DMI product_uuid, then board_serial", function() {
	assertEq(hwidSource(io({ [DMI + "product_uuid"]: "4c4c4544-0042-3510-8051-b4c04f4e3132\n", [DMI + "board_serial"]: "BS1" })),
		"4c4c4544-0042-3510-8051-b4c04f4e3132");
	assertEq(hwidSource(io({ [DMI + "product_uuid"]: "03000200-0400-0500-0006-000700080009", [DMI + "board_serial"]: "BS-42\n" })), "BS-42");
});

test("board.json label_macaddr precedes NIC MACs", function() {
	let files = nic({ "/etc/board.json": '{"system":{"label_macaddr":"C6:98:5F:51:7B:2F"}}' }, "eth0", "02:11:22:33:44:55", 0);
	assertEq(hwidSource(io(files, { [NETDIR]: [ "eth0" ] })), "c6:98:5f:51:7b:2f");
});

test("NIC MAC: WAN from board.json first, then eth* by name, only addr_assign_type=0", function() {
	let files = { "/etc/board.json": '{"network":{"wan":{"device":"eth1"}}}' };
	nic(files, "eth0", "aa:00:00:00:00:01", 0);
	nic(files, "eth1", "aa:00:00:00:00:02", 0);
	assertEq(hwidSource(io(files, { [NETDIR]: [ "eth0", "eth1", "br-lan" ] })), "aa:00:00:00:00:02");
	nic(files, "eth1", "aa:00:00:00:00:02", 3);
	assertEq(hwidSource(io(files, { [NETDIR]: [ "eth1", "eth0" ] })), "aa:00:00:00:00:01");
	let legacy = nic({ "/etc/board.json": '{"network":{"wan":{"ifname":"eth9"}}}' }, "eth9", "aa:00:00:00:00:09", 0);
	assertEq(hwidSource(io(legacy, { [NETDIR]: [] })), "aa:00:00:00:00:09");
});

test("NIC names outside eth* are ignored unless board.json names them WAN", function() {
	let files = nic({}, "br-lan", "aa:00:00:00:00:01", 0);
	assertEq(hwidSource(io(files, { [NETDIR]: [ "br-lan" ] })), null);
});

test("wireless phy MAC is the last resort", function() {
	let files = { [PHY + "phy0/macaddress"]: "00:00:00:00:00:00", [PHY + "phy1/macaddress"]: "aa:bb:cc:00:00:01\n" };
	assertEq(hwidSource(io(files, { [NETDIR]: [], [PHYDIR]: [ "phy1", "phy0" ] })), "aa:bb:cc:00:00:01");
});

test("garbage values are skipped in favour of the next source", function() {
	for (let bad in [ "", "  \n", "0000000000000000", "FFFFFFFF", "ffff-ffff", "\x00", "To be filled by O.E.M.", "Default string",
		"0123456789", "Not Specified" ]) {
		let files = { [DT]: bad, [DMI + "board_serial"]: "GOOD" };
		assertEq(hwidSource(io(files)), "GOOD", "bad=" + bad);
	}
});

test("MAC filter rejects multicast, zero, broadcast and malformed", function() {
	for (let bad in [ "01:00:5e:00:00:01", "00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "aa:bb:cc", "zz:00:00:00:00:01" ]) {
		let files = nic({ "/etc/board.json": '{"system":{"label_macaddr":"' + bad + '"}}' }, "eth0", bad, 0);
		files[PHY + "phy0/macaddress"] = "aa:bb:cc:00:00:01";
		assertEq(hwidSource(io(files, { [NETDIR]: [ "eth0" ], [PHYDIR]: [ "phy0" ] })), "aa:bb:cc:00:00:01", "bad=" + bad);
	}
});

test("malformed board.json does not break the chain", function() {
	let files = nic({ "/etc/board.json": "{not json" }, "eth0", "aa:00:00:00:00:01", 0);
	assertEq(hwidSource(io(files, { [NETDIR]: [ "eth0" ] })), "aa:00:00:00:00:01");
});

test("no source at all -> HWID unavailable and nothing is hashed", function() {
	let fake = io({}, {});
	assertEq(deviceHwid(fake), null);
	assertEq(fake.hashed, []);
});

test("HWID = first 32 hex of sha256 over the prefixed value", function() {
	let fake = io({ [DT]: "7b4e1234abcd9686" });
	assertEq(deviceHwid(fake), "ab23456789abcdef0123456789abcdef");
	assertEq(fake.hashed, [ "monkey-business:7b4e1234abcd9686" ]);
});

test("broken digest output -> HWID unavailable", function() {
	let fake = io({ [DT]: "7b4e1234abcd9686" });
	fake.sha256 = function() { return null; };
	assertEq(deviceHwid(fake), null);
	fake.sha256 = function() { return "abc"; };
	assertEq(deviceHwid(fake), null);
});

exit(run());
