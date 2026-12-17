//! Public lightwalletd hosts recognized by the wallet.

/// Legacy development server used by both networks on distinct ports.
pub const DEV_LIGHTD_HOST: &str = "64.23.167.130";
/// Public mainnet lightwalletd hosts, including legacy aliases.
pub const MAINNET_LIGHTD_HOSTS: &[&str] = &[
    "lightd1.pirate.black",
    "lightd1.piratechain.com",
    "pirate.mathnodes.com",
    "arrr.qortal.link",
    "arrr2.qortal.link",
    "arrr3.qortal.link",
    "lightwalletd1.cryptoforge.cc",
    "lightwalletd2.cryptoforge.cc",
    "4kbfoltkqir44ab62l6dhkovugdrdevxzjtp6duv6gga3ixoe6kwkcqd.onion",
    "ibdhmxvqg3imgf67el6y2zxakuf37h3dyug4ujpa6qb7zvrz7sacmnqd.onion",
    "5vjlbxmzx4gjfuwcot2qtfjdnxodzpe4jsw3ckx7i4maltz7j5qa.b32.i2p",
];
/// Public Ironwood testnet lightwalletd hosts.
pub const IRONWOOD_TESTNET_LIGHTD_HOSTS: &[&str] = &[
    "testlightwalletd1.cryptoforge.cc",
    "testlightwalletd2.cryptoforge.cc",
    "6rwymqddf6dxaphftoy5n3wfgpgwut2upf2lnk6shimjkum2z6uq.b32.i2p",
    "g4vk6mdenflhm5j2c4kiujwkox7ygyftdfhwai6clgye4br2ujlq.b32.i2p",
    "lzciy5lpujcqz42vtbr523ceik6rkzlvwtknxfnpyxcskpmx3swkfryd.onion",
    "iwfhfhwyg6gfm3mqpe5clnwi5oh652hsd2aq4hiael7m7syl4nkyxiqd.onion",
];
