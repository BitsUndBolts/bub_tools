# Makes IOSPEED.BIN, the 128 KB link test file IOSCORE checks byte by byte.
s = 1
b = bytearray()
for i in range(131072):
    s = (s * 25173 + 13849) & 0xFFFF
    b.append(s >> 8)
open("IOSPEED.BIN", "wb").write(b)
