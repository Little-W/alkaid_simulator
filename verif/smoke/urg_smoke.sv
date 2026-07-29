module urg_smoke;
    logic [3:0] count;

    initial begin
        count = '0;
        repeat (4) begin
            #1 count++;
        end
        if (count == 4) $finish;
        else $fatal(1, "counter mismatch");
    end
endmodule
