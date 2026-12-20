`include "constants.sv"

class ready_valid #(
    int addr_size = `DATA_ADDR_SIZE,
    int data_size = `DATA_WORD_SIZE
);
    typedef struct {
        logic rw;
        logic valid;
        logic [addr_size-1:0] addr;
        logic [data_size-1:0] data;
    } rv_req_iface;

    typedef struct {
        logic ready;
        logic [data_size-1:0] data;
    } rv_res_iface;
endclass
