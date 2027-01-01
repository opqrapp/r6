#import "Services.h"
#import "ProfilerCounters.h"
#import <Network/Network.h>

static const size_t headerLimit = 16 * 1024;
static const NSUInteger connectionLimit = 8;

// All callbacks and lifetime changes are serialized on the main queue.
// Blood checks the HTTP request, browser state, and provider response.
@implementation R6LoginListener {
    nw_listener_t _listener;
    NSMutableSet<nw_connection_t> *_connections;
    NSData *_state;
    NSData *_product;
    R6LoginReply _reply;
    uint16_t _port;
    bool _closed;
}

- (instancetype)initWithState:(NSString *)state product:(NSString *)product {
    self = [super init];
    if (!self) return nil;
    nw_parameters_t parameters = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL,
                                                                  NW_PARAMETERS_DEFAULT_CONFIGURATION);
    nw_endpoint_t local = nw_endpoint_create_host("127.0.0.1", "0");
    if (!parameters || !local) return nil;
    nw_parameters_set_local_endpoint(parameters, local);
    _listener = nw_listener_create(parameters);
    if (!_listener) return nil;
    _connections = [NSMutableSet set];
    _state = [state dataUsingEncoding:NSUTF8StringEncoding];
    _product = [product dataUsingEncoding:NSUTF8StringEncoding];
    return self;
}

- (void)resolve:(NSString *)value status:(uint64_t)status {
    R6LoginReply reply = _reply;
    _reply = nil;
    if (reply) reply(value, status);
}

- (void)finish:(NSString *)value status:(uint64_t)status {
    if (_closed) return;
    _closed = true;
    nw_listener_cancel(_listener);
    for (nw_connection_t connection in _connections) nw_connection_cancel(connection);
    [_connections removeAllObjects];
    [self resolve:value status:status];
}

- (void)timeout {
    [self finish:nil status:5];
}

- (void)close {
    [self finish:nil status:2];
}

- (void)update:(nw_listener_state_t)state {
    if (_closed) return;
    if (state == nw_listener_state_failed || state == nw_listener_state_cancelled) {
        [self finish:nil status:4];
    } else if (state == nw_listener_state_ready && !_port) {
        _port = nw_listener_get_port(_listener);
        if (!_port) return;
        NSString *uri = [NSString stringWithFormat:@"http://127.0.0.1:%u/callback", _port];
        [self resolve:uri status:1];
    }
}

- (void)start:(R6LoginReply)reply {
    if (_reply || _closed || _port) { reply(nil, 4); return; }
    _reply = [reply copy];
    __weak R6LoginListener *weak = self;
    nw_listener_set_queue(_listener, dispatch_get_main_queue());
    nw_listener_set_state_changed_handler(_listener, ^(nw_listener_state_t state, nw_error_t error) {
        (void)error;
        [weak update:state];
    });
    nw_listener_set_new_connection_handler(_listener, ^(nw_connection_t connection) {
        R6LoginListener *owner = weak;
        if (!owner) { nw_connection_cancel(connection); return; }
        [owner accept:connection];
    });
    nw_listener_start(_listener);
}

- (void)receive:(R6LoginReply)reply {
    if (!_port || _closed || _reply) { reply(nil, 4); return; }
    _reply = [reply copy];
}

- (void)accept:(nw_connection_t)connection {
    if (_closed || !_port || !_reply || _connections.count >= connectionLimit) {
        nw_connection_cancel(connection);
        return;
    }
    [_connections addObject:connection];
    nw_connection_set_queue(connection, dispatch_get_main_queue());
    nw_connection_start(connection);
    [self read:connection header:[NSMutableData data]];
}

- (void)read:(nw_connection_t)connection header:(NSMutableData *)header {
    __weak R6LoginListener *weak = self;
    nw_connection_receive(connection, 1, (uint32_t)(headerLimit - header.length),
        ^(dispatch_data_t data, nw_content_context_t context, bool ended, nw_error_t error) {
            (void)context;
            R6LoginListener *owner = weak;
            if (!owner || ![owner->_connections containsObject:connection]) return;
            if (data) {
                HGRecordProfilerTraffic(0, dispatch_data_get_size(data));
                [header appendData:(NSData *)data];
            }
            NSData *end = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
            NSRange range = [header rangeOfData:end options:0 range:NSMakeRange(0, header.length)];
            if (range.location != NSNotFound) {
                header.length = range.location;
                [owner respond:connection request:header];
            } else if (data && !ended && !error && header.length < headerLimit) {
                [owner read:connection header:header];
            } else {
                [owner respond:connection request:[NSData data]];
            }
        });
}

- (void)respond:(nw_connection_t)connection request:(NSData *)request {
    [_connections removeObject:connection];
    uint8_t code[4097] = {0};
    uint8_t response[4096];
#ifndef R6_BLOOD_UNIT
    if (blood_thread_enter() != 0) { nw_connection_cancel(connection); return; }
#endif
    uint64_t status = r6_oauth_callback(request.bytes, request.length, _port, _state.bytes, _state.length,
                                        code, sizeof(code));
#ifndef R6_BLOOD_UNIT
    if (blood_last_trap_code() != 0) status = 0;
#endif
    uint64_t size = r6_oauth_reply(status != 0, _product.bytes, _product.length, response, sizeof(response));
#ifndef R6_BLOOD_UNIT
    if (blood_last_trap_code() != 0) size = 0;
#endif
    if (!size || size > sizeof(response)) {
        nw_connection_cancel(connection);
        return;
    }
    dispatch_data_t data = dispatch_data_create(response, size, dispatch_get_main_queue(), DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    nw_connection_send(connection, data, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, true, ^(nw_error_t error) {
        if (!error) HGRecordProfilerTraffic(size, 0);
        nw_connection_cancel(connection);
    });
    if (status) {
        NSString *value = status == 1 ? [NSString stringWithUTF8String:(const char *)code] : nil;
        [self finish:value status:status];
    }
}

@end
