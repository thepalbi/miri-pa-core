# !dmem[0x100] = 40

li x1, 0x100
li x3, 0x200
lw x2, 0(x1) # x2 = 40
sw x2, 0(x3)
li x2, 0 # clear x2 for test verification
lw x2, 0(x3) # re-load stored word from cache for test assertion
# ----------------------------------------
# force flush cache by occupying idx=0
# this will trigger the write-back to mem
# ----------------------------------------
li x1, 0x300
lw x1, 0(x1)
li x1, 0x400
lw x1, 0(x1)

# ?rf[2] == 40
# ?dmem[0x200] == 40
