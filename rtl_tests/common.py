from cocotb.triggers import RisingEdge


async def ready_valid_access(
    *,
    clk,
    req_valid,
    req_rw,
    req_addr,
    req_data,
    res_ready,
    res_data,
    rw,
    addr,
    data=0,
    timeout_cycles=40,
):
    """Issue one request on a ready/valid request/response port.

    Request fields are held until the response handshake completes. Returns
    (response_data, cycles), where cycles is counted from the edge that
    accepts req_valid.
    """
    await RisingEdge(clk)
    req_rw.value = rw
    req_addr.value = addr
    req_data.value = data
    req_valid.value = 1

    # Let the slave accept req_valid on the next rising edge.
    await RisingEdge(clk)

    try:
        for cycles in range(1, timeout_cycles):
            if int(res_ready.value):
                return int(res_data.value), cycles
            await RisingEdge(clk)

        kind = "write" if rw else "read"
        raise AssertionError(
            f"timeout waiting for res_ready on {kind} addr=0x{addr:03x}"
        )
    finally:
        req_valid.value = 0
