# !dmem[0x10] = 40

li x1, 0x10
li x3, 0x20
lw x2, 0(x1) # x2 = 40
sw x2, 0(x3)

# ?dmem[0x20] == 40
