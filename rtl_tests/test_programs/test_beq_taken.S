    addi x1, x0, 5
    addi x2, x0, 5
    beq  x1, x2, skip
    addi x4, x0, 1
    jal x0, end
skip:
    addi x4, x0, 2
end:
    jal x0, end

# ?rf[1] == 5
# ?rf[2] == 5
# ?rf[3] == 0
# ?rf[4] == 2
