/// A varint keeps 7 bits of the number in each byte. The highest bit says
/// whether another byte follows.
const varintPayloadMask = 0x7F;
const varintContinuationBit = 0x80;

/// Maps 0, -1, 1, -2, … to 0, 1, 2, 3, …, so that small numbers of either
/// sign make short varints.
int zigzagEncode(int value) => (value << 1) ^ (value >> 63);

int zigzagDecode(int encoded) => (encoded >>> 1) ^ -(encoded & 1);
