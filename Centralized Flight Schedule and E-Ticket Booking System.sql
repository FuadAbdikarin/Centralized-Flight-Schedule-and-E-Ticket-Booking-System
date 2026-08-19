/*==============================================================================
  PROJECT : Centralized Flight Schedule and E-Ticket Booking System
  AUTHORs : 
  1. Fuad Abdikarin Abukar
  2. Abdikani Muse Mohamed
  3. Abdirahman Mohamed Ahmed
==============================================================================*/

SET SERVEROUTPUT ON;

/*==============================================================================
  SECTION 1 — SCHEMA
  Drops any existing objects (safe re-run), then creates all sequences,
  tables, and constraints used by the system.
==============================================================================*/

-- Clean slate: drop objects if they already exist (safe re-run)
BEGIN
    FOR obj IN (
        SELECT object_name, object_type
        FROM   user_objects
        WHERE  object_name IN ('PAYMENTS','TICKETS','BOOKINGS','FLIGHTS',
                                'AIRCRAFT','PASSENGERS','AIRPORTS',
                                'BOOKING_AUDIT')
        AND    object_type IN ('TABLE')
    ) LOOP
        EXECUTE IMMEDIATE 'DROP TABLE ' || obj.object_name || ' CASCADE CONSTRAINTS PURGE';
    END LOOP;

    FOR seq IN (
        SELECT sequence_name FROM user_sequences
        WHERE sequence_name IN ('SEQ_AIRPORT_ID','SEQ_AIRCRAFT_ID','SEQ_FLIGHT_ID',
                                 'SEQ_PASSENGER_ID','SEQ_BOOKING_ID','SEQ_TICKET_ID',
                                 'SEQ_PAYMENT_ID','SEQ_AUDIT_ID')
    ) LOOP
        EXECUTE IMMEDIATE 'DROP SEQUENCE ' || seq.sequence_name;
    END LOOP;
END;
/

-- ----------------------------------------------------------------------------
-- Sequences
-- ----------------------------------------------------------------------------
CREATE SEQUENCE seq_airport_id   START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_aircraft_id  START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_flight_id    START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_passenger_id START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_booking_id   START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_ticket_id    START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_payment_id   START WITH 1 INCREMENT BY 1;
CREATE SEQUENCE seq_audit_id     START WITH 1 INCREMENT BY 1;

-- ----------------------------------------------------------------------------
-- Table: AIRPORTS
-- ----------------------------------------------------------------------------
CREATE TABLE airports (
    airport_id      NUMBER          PRIMARY KEY,
    airport_code    VARCHAR2(3)     NOT NULL UNIQUE,   -- e.g. MGQ, NBO
    airport_name    VARCHAR2(100)   NOT NULL,
    city            VARCHAR2(60)    NOT NULL,
    country         VARCHAR2(60)    NOT NULL
);

-- ----------------------------------------------------------------------------
-- Table: AIRCRAFT
-- ----------------------------------------------------------------------------
CREATE TABLE aircraft (
    aircraft_id     NUMBER          PRIMARY KEY,
    aircraft_model  VARCHAR2(50)    NOT NULL,          -- e.g. Boeing 737-800
    total_seats     NUMBER(4)       NOT NULL CHECK (total_seats > 0)
);

-- ----------------------------------------------------------------------------
-- Table: FLIGHTS
-- ----------------------------------------------------------------------------
CREATE TABLE flights (
    flight_id          NUMBER          PRIMARY KEY,
    flight_number      VARCHAR2(10)    NOT NULL UNIQUE,
    aircraft_id        NUMBER          NOT NULL,
    departure_airport  NUMBER          NOT NULL,
    arrival_airport    NUMBER          NOT NULL,
    departure_time     DATE            NOT NULL,
    arrival_time       DATE            NOT NULL,
    base_fare          NUMBER(10,2)    NOT NULL CHECK (base_fare > 0),
    available_seats    NUMBER(4)       NOT NULL CHECK (available_seats >= 0),
    flight_status       VARCHAR2(15)    DEFAULT 'SCHEDULED'
                        CHECK (flight_status IN ('SCHEDULED','DELAYED','CANCELLED','COMPLETED')),
    CONSTRAINT fk_flight_aircraft FOREIGN KEY (aircraft_id) REFERENCES aircraft(aircraft_id),
    CONSTRAINT fk_flight_dep_apt  FOREIGN KEY (departure_airport) REFERENCES airports(airport_id),
    CONSTRAINT fk_flight_arr_apt  FOREIGN KEY (arrival_airport) REFERENCES airports(airport_id),
    CONSTRAINT chk_route_diff CHECK (departure_airport <> arrival_airport),
    CONSTRAINT chk_arr_after_dep CHECK (arrival_time > departure_time)
);

-- ----------------------------------------------------------------------------
-- Table: PASSENGERS
-- ----------------------------------------------------------------------------
CREATE TABLE passengers (
    passenger_id    NUMBER          PRIMARY KEY,
    full_name       VARCHAR2(100)   NOT NULL,
    email           VARCHAR2(100)   NOT NULL UNIQUE,
    phone           VARCHAR2(20),
    passport_number VARCHAR2(20)    NOT NULL UNIQUE
);

-- ----------------------------------------------------------------------------
-- Table: BOOKINGS
-- ----------------------------------------------------------------------------
CREATE TABLE bookings (
    booking_id      NUMBER          PRIMARY KEY,
    passenger_id    NUMBER          NOT NULL,
    flight_id       NUMBER          NOT NULL,
    booking_date    DATE            DEFAULT SYSDATE NOT NULL,
    seat_number     VARCHAR2(5),
    booking_status  VARCHAR2(15)    DEFAULT 'CONFIRMED'
                    CHECK (booking_status IN ('CONFIRMED','CANCELLED')),
    fare_amount     NUMBER(10,2)    NOT NULL,
    CONSTRAINT fk_booking_passenger FOREIGN KEY (passenger_id) REFERENCES passengers(passenger_id),
    CONSTRAINT fk_booking_flight    FOREIGN KEY (flight_id) REFERENCES flights(flight_id)
);

-- ----------------------------------------------------------------------------
-- Table: TICKETS (the e-ticket issued once a booking is confirmed)
-- ----------------------------------------------------------------------------
CREATE TABLE tickets (
    ticket_id       NUMBER          PRIMARY KEY,
    booking_id      NUMBER          NOT NULL UNIQUE,
    ticket_number   VARCHAR2(20)    NOT NULL UNIQUE,
    issue_date      DATE            DEFAULT SYSDATE NOT NULL,
    CONSTRAINT fk_ticket_booking FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
);

-- ----------------------------------------------------------------------------
-- Table: PAYMENTS
-- ----------------------------------------------------------------------------
CREATE TABLE payments (
    payment_id      NUMBER          PRIMARY KEY,
    booking_id      NUMBER          NOT NULL,
    amount_paid     NUMBER(10,2)    NOT NULL CHECK (amount_paid > 0),
    payment_date    DATE            DEFAULT SYSDATE NOT NULL,
    payment_method  VARCHAR2(20)    CHECK (payment_method IN ('CASH','CARD','MOBILE_MONEY')),
    CONSTRAINT fk_payment_booking FOREIGN KEY (booking_id) REFERENCES bookings(booking_id)
);

-- ----------------------------------------------------------------------------
-- Table: BOOKING_AUDIT (audit trail populated automatically by triggers)
-- ----------------------------------------------------------------------------
CREATE TABLE booking_audit (
    audit_id        NUMBER          PRIMARY KEY,
    booking_id      NUMBER          NOT NULL,
    action_type     VARCHAR2(20)    NOT NULL,   -- e.g. 'BOOKING_CREATED', 'BOOKING_CANCELLED'
    action_date     DATE            DEFAULT SYSDATE NOT NULL,
    action_detail   VARCHAR2(200)
);



-- Trigger: trg_booking_audit_insert
-- Fires AFTER INSERT ON bookings.
-- Automatically logs every new booking into BOOKING_AUDIT.
CREATE OR REPLACE TRIGGER trg_booking_audit_insert
AFTER INSERT ON bookings
FOR EACH ROW
BEGIN
    INSERT INTO booking_audit (audit_id, booking_id, action_type, action_detail)
    VALUES (
        seq_audit_id.NEXTVAL,
        :NEW.booking_id,
        'BOOKING_CREATED',
        'Booking created for passenger ' || :NEW.passenger_id ||
        ' on flight ' || :NEW.flight_id
    );
END;
/

-- Trigger: trg_booking_audit_update
-- Fires AFTER UPDATE OF booking_status ON bookings, only when the new
-- status is 'CANCELLED'. Logs the cancellation event separately from
-- the original booking-creation entry.
CREATE OR REPLACE TRIGGER trg_booking_audit_update
AFTER UPDATE OF booking_status ON bookings
FOR EACH ROW
WHEN (NEW.booking_status = 'CANCELLED')
BEGIN
    INSERT INTO booking_audit (audit_id, booking_id, action_type, action_detail)
    VALUES (
        seq_audit_id.NEXTVAL,
        :NEW.booking_id,
        'BOOKING_CANCELLED',
        'Booking ' || :NEW.booking_id || ' was cancelled'
    );
END;
/

-- Trigger: trg_flights_seat_check
-- Fires BEFORE UPDATE OF available_seats ON flights.
-- Defense-in-depth guard that rejects any update which would drive a
-- flight's available seat count below zero, even from outside the package.
CREATE OR REPLACE TRIGGER trg_flights_seat_check
BEFORE UPDATE OF available_seats ON flights
FOR EACH ROW
BEGIN
    IF :NEW.available_seats < 0 THEN
        RAISE_APPLICATION_ERROR(-20010, 'Available seats cannot go below zero.');
    END IF;
END;
/


/*==============================================================================
  PACKAGE: FLIGHT_BOOKING_PKG
  All business logic (booking, payment, cancellation, reporting) is
  bundled into a single package so the rules are enforced identically
  no matter which application or script calls them.
==============================================================================*/

-- ----------------------------------------------------------------------------
-- Package specification
-- ----------------------------------------------------------------------------
CREATE OR REPLACE PACKAGE flight_booking_pkg AS

    -- Custom exceptions
    e_no_seats_available  EXCEPTION;
    e_invalid_booking     EXCEPTION;
    e_already_cancelled   EXCEPTION;

    -- Record type: summarises a flight for reporting/manifest use
    TYPE flight_summary_rec IS RECORD (
        flight_number   flights.flight_number%TYPE,
        departure_city  airports.city%TYPE,
        arrival_city    airports.city%TYPE,
        departure_time  flights.departure_time%TYPE,
        seats_left      flights.available_seats%TYPE
    );

    -- Collection type: a table of passenger names for a manifest
    TYPE passenger_name_list IS TABLE OF passengers.full_name%TYPE
        INDEX BY PLS_INTEGER;

    -- Function: returns the number of available seats for a flight
    FUNCTION get_available_seats(p_flight_id IN flights.flight_id%TYPE)
        RETURN NUMBER;

    -- Function: calculates fare (base fare, can extend with surcharges)
    FUNCTION calculate_fare(p_flight_id IN flights.flight_id%TYPE)
        RETURN NUMBER;

    -- Function: returns a populated flight_summary_rec for one flight
    FUNCTION get_flight_summary(p_flight_id IN flights.flight_id%TYPE)
        RETURN flight_summary_rec;

    -- Procedure: books a ticket (creates booking + ticket, decrements seats)
    PROCEDURE book_ticket(
        p_passenger_id  IN  passengers.passenger_id%TYPE,
        p_flight_id     IN  flights.flight_id%TYPE,
        p_seat_number   IN  bookings.seat_number%TYPE,
        p_booking_id    OUT bookings.booking_id%TYPE,
        p_ticket_number OUT tickets.ticket_number%TYPE
    );

    -- Procedure: cancels a booking (restores seat, marks ticket cancelled)
    PROCEDURE cancel_ticket(p_booking_id IN bookings.booking_id%TYPE);

    -- Procedure: records a payment against a booking
    PROCEDURE make_payment(
        p_booking_id      IN bookings.booking_id%TYPE,
        p_amount          IN payments.amount_paid%TYPE,
        p_payment_method  IN payments.payment_method%TYPE
    );

    -- Procedure: prints passenger manifest for a flight using a collection
    PROCEDURE print_passenger_manifest(p_flight_id IN flights.flight_id%TYPE);

END flight_booking_pkg;
/

-- ----------------------------------------------------------------------------
-- Package body
-- ----------------------------------------------------------------------------
CREATE OR REPLACE PACKAGE BODY flight_booking_pkg AS

    -- Function: get_available_seats
    -- Returns the number of seats currently available on a given flight.
    FUNCTION get_available_seats(p_flight_id IN flights.flight_id%TYPE)
        RETURN NUMBER
    IS
        v_seats flights.available_seats%TYPE;
    BEGIN
        SELECT available_seats
        INTO   v_seats
        FROM   flights
        WHERE  flight_id = p_flight_id;

        RETURN v_seats;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20001, 'Flight ID ' || p_flight_id || ' does not exist.');
    END get_available_seats;


    -- Function: calculate_fare
    -- Returns the current fare for a flight. Applies a 15% "high demand"
    -- surcharge automatically when remaining seats fall to or below 10%
    -- of the aircraft's total capacity.
    FUNCTION calculate_fare(p_flight_id IN flights.flight_id%TYPE)
        RETURN NUMBER
    IS
        v_fare         flights.base_fare%TYPE;
        v_threshold    NUMBER;
        v_seats_left   NUMBER;
    BEGIN
        SELECT base_fare
        INTO   v_fare
        FROM   flights
        WHERE  flight_id = p_flight_id;

        -- The join result is fetched into v_threshold first, since a
        -- multi-table SELECT cannot sit directly inside an IF condition.
        SELECT a.total_seats * 0.10
        INTO   v_threshold
        FROM   flights f
        JOIN   aircraft a ON f.aircraft_id = a.aircraft_id
        WHERE  f.flight_id = p_flight_id;

        v_seats_left := get_available_seats(p_flight_id);

        IF v_seats_left <= v_threshold THEN
            v_fare := v_fare * 1.15;
        END IF;

        RETURN ROUND(v_fare, 2);
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20001, 'Flight ID ' || p_flight_id || ' does not exist.');
    END calculate_fare;


    -- Function: get_flight_summary
    -- Returns a single flight_summary_rec record bundling a flight's
    -- number, route, departure time, and remaining seats.
    FUNCTION get_flight_summary(p_flight_id IN flights.flight_id%TYPE)
        RETURN flight_summary_rec
    IS
        v_summary flight_summary_rec;
    BEGIN
        SELECT f.flight_number, dep.city, arr.city, f.departure_time, f.available_seats
        INTO   v_summary.flight_number, v_summary.departure_city,
               v_summary.arrival_city, v_summary.departure_time, v_summary.seats_left
        FROM   flights f
        JOIN   airports dep ON f.departure_airport = dep.airport_id
        JOIN   airports arr ON f.arrival_airport   = arr.airport_id
        WHERE  f.flight_id = p_flight_id;

        RETURN v_summary;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20001, 'Flight ID ' || p_flight_id || ' does not exist.');
    END get_flight_summary;


    -- Procedure: book_ticket
    -- Checks seat availability, calculates the fare, inserts the booking,
    -- decrements the flight's seat count, and issues an e-ticket — all
    -- inside one transaction that commits only on full success.
    PROCEDURE book_ticket(
        p_passenger_id  IN  passengers.passenger_id%TYPE,
        p_flight_id     IN  flights.flight_id%TYPE,
        p_seat_number   IN  bookings.seat_number%TYPE,
        p_booking_id    OUT bookings.booking_id%TYPE,
        p_ticket_number OUT tickets.ticket_number%TYPE
    )
    IS
        v_seats_left  flights.available_seats%TYPE;
        v_fare        NUMBER;
        v_new_booking bookings.booking_id%TYPE;
    BEGIN
        v_seats_left := get_available_seats(p_flight_id);

        IF v_seats_left <= 0 THEN
            RAISE e_no_seats_available;
        END IF;

        v_fare := calculate_fare(p_flight_id);

        -- Create the booking
        v_new_booking := seq_booking_id.NEXTVAL;

        INSERT INTO bookings (booking_id, passenger_id, flight_id, seat_number, fare_amount)
        VALUES (v_new_booking, p_passenger_id, p_flight_id, p_seat_number, v_fare);

        -- Decrement available seats on the flight
        UPDATE flights
        SET    available_seats = available_seats - 1
        WHERE  flight_id = p_flight_id;

        -- Issue the e-ticket
        p_ticket_number := 'TKT-' || p_flight_id || '-' || v_new_booking;

        INSERT INTO tickets (ticket_id, booking_id, ticket_number)
        VALUES (seq_ticket_id.NEXTVAL, v_new_booking, p_ticket_number);

        p_booking_id := v_new_booking;

        COMMIT;

    EXCEPTION
        WHEN e_no_seats_available THEN
            ROLLBACK;
            RAISE_APPLICATION_ERROR(-20002, 'No available seats on flight ' || p_flight_id || '.');
        WHEN OTHERS THEN
            ROLLBACK;
            RAISE;
    END book_ticket;


    -- Procedure: cancel_ticket
    -- Cancels a confirmed booking and restores its seat to the flight's
    -- inventory. Rejects an attempt to cancel an already-cancelled booking.
    PROCEDURE cancel_ticket(p_booking_id IN bookings.booking_id%TYPE)
    IS
        v_status   bookings.booking_status%TYPE;
        v_flight   bookings.flight_id%TYPE;
    BEGIN
        SELECT booking_status, flight_id
        INTO   v_status, v_flight
        FROM   bookings
        WHERE  booking_id = p_booking_id;

        IF v_status = 'CANCELLED' THEN
            RAISE e_already_cancelled;
        END IF;

        UPDATE bookings
        SET    booking_status = 'CANCELLED'
        WHERE  booking_id = p_booking_id;

        UPDATE flights
        SET    available_seats = available_seats + 1
        WHERE  flight_id = v_flight;

        COMMIT;

    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            ROLLBACK;
            RAISE_APPLICATION_ERROR(-20003, 'Booking ID ' || p_booking_id || ' does not exist.');
        WHEN e_already_cancelled THEN
            ROLLBACK;
            RAISE_APPLICATION_ERROR(-20004, 'Booking ' || p_booking_id || ' is already cancelled.');
        WHEN OTHERS THEN
            ROLLBACK;
            RAISE;
    END cancel_ticket;


    -- Procedure: make_payment
    -- Records a payment against a booking. Blocks payment on any booking
    -- that has already been cancelled.
    PROCEDURE make_payment(
        p_booking_id      IN bookings.booking_id%TYPE,
        p_amount          IN payments.amount_paid%TYPE,
        p_payment_method  IN payments.payment_method%TYPE
    )
    IS
        v_status bookings.booking_status%TYPE;
    BEGIN
        SELECT booking_status
        INTO   v_status
        FROM   bookings
        WHERE  booking_id = p_booking_id;

        IF v_status = 'CANCELLED' THEN
            RAISE e_invalid_booking;
        END IF;

        INSERT INTO payments (payment_id, booking_id, amount_paid, payment_method)
        VALUES (seq_payment_id.NEXTVAL, p_booking_id, p_amount, p_payment_method);

        COMMIT;

    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            ROLLBACK;
            RAISE_APPLICATION_ERROR(-20003, 'Booking ID ' || p_booking_id || ' does not exist.');
        WHEN e_invalid_booking THEN
            ROLLBACK;
            RAISE_APPLICATION_ERROR(-20005, 'Cannot pay for a cancelled booking (' || p_booking_id || ').');
        WHEN OTHERS THEN
            ROLLBACK;
            RAISE;
    END make_payment;


    -- Procedure: print_passenger_manifest
    -- Demonstrates a record type (flight_summary_rec) and a collection
    -- (passenger_name_list) working together to build and print a
    -- flight's passenger roster.
    PROCEDURE print_passenger_manifest(p_flight_id IN flights.flight_id%TYPE)
    IS
        v_summary    flight_summary_rec;
        v_names      passenger_name_list;
        v_idx        PLS_INTEGER := 0;
    BEGIN
        v_summary := get_flight_summary(p_flight_id);

        DBMS_OUTPUT.PUT_LINE('=====================================================');
        DBMS_OUTPUT.PUT_LINE('Flight Manifest: ' || v_summary.flight_number);
        DBMS_OUTPUT.PUT_LINE('Route: ' || v_summary.departure_city || ' -> ' || v_summary.arrival_city);
        DBMS_OUTPUT.PUT_LINE('Departure: ' || TO_CHAR(v_summary.departure_time, 'DD-MON-YYYY HH24:MI'));
        DBMS_OUTPUT.PUT_LINE('Seats remaining: ' || v_summary.seats_left);
        DBMS_OUTPUT.PUT_LINE('-----------------------------------------------------');

        FOR rec IN (
            SELECT p.full_name
            FROM   bookings b
            JOIN   passengers p ON b.passenger_id = p.passenger_id
            WHERE  b.flight_id = p_flight_id
            AND    b.booking_status = 'CONFIRMED'
            ORDER  BY b.booking_id
        ) LOOP
            v_idx := v_idx + 1;
            v_names(v_idx) := rec.full_name;
        END LOOP;

        IF v_names.COUNT = 0 THEN
            DBMS_OUTPUT.PUT_LINE('No confirmed passengers on this flight yet.');
        ELSE
            FOR i IN v_names.FIRST .. v_names.LAST LOOP
                DBMS_OUTPUT.PUT_LINE(i || '. ' || v_names(i));
            END LOOP;
        END IF;

        DBMS_OUTPUT.PUT_LINE('=====================================================');
    END print_passenger_manifest;

END flight_booking_pkg;
/

/*==============================================================================
  
  Inserts reference data: airports, aircraft, flights, and passengers.
==============================================================================*/

-- Airports
INSERT INTO airports (airport_id, airport_code, airport_name, city, country)
VALUES (seq_airport_id.NEXTVAL, 'MGQ', 'Aden Adde International Airport', 'Mogadishu', 'Somalia');

INSERT INTO airports (airport_id, airport_code, airport_name, city, country)
VALUES (seq_airport_id.NEXTVAL, 'NBO', 'Jomo Kenyatta International Airport', 'Nairobi', 'Kenya');

INSERT INTO airports (airport_id, airport_code, airport_name, city, country)
VALUES (seq_airport_id.NEXTVAL, 'DXB', 'Dubai International Airport', 'Dubai', 'UAE');

INSERT INTO airports (airport_id, airport_code, airport_name, city, country)
VALUES (seq_airport_id.NEXTVAL, 'IST', 'Istanbul Airport', 'Istanbul', 'Turkey');

-- Aircraft
INSERT INTO aircraft (aircraft_id, aircraft_model, total_seats)
VALUES (seq_aircraft_id.NEXTVAL, 'Boeing 737-800', 20);   -- small capacity to demo "high demand" surcharge easily

INSERT INTO aircraft (aircraft_id, aircraft_model, total_seats)
VALUES (seq_aircraft_id.NEXTVAL, 'Airbus A330', 250);

-- Flights
-- Flight 1: Mogadishu -> Nairobi, small plane, low seat count for demo purposes
INSERT INTO flights (flight_id, flight_number, aircraft_id, departure_airport,
                      arrival_airport, departure_time, arrival_time, base_fare,
                      available_seats)
VALUES (seq_flight_id.NEXTVAL, 'SM101', 1, 1, 2,
        SYSDATE + 7, SYSDATE + 7 + (2/24), 150.00, 20);

-- Flight 2: Mogadishu -> Dubai, big plane
INSERT INTO flights (flight_id, flight_number, aircraft_id, departure_airport,
                      arrival_airport, departure_time, arrival_time, base_fare,
                      available_seats)
VALUES (seq_flight_id.NEXTVAL, 'SM202', 2, 1, 3,
        SYSDATE + 10, SYSDATE + 10 + (4/24), 320.00, 250);

-- Flight 3: Dubai -> Istanbul
INSERT INTO flights (flight_id, flight_number, aircraft_id, departure_airport,
                      arrival_airport, departure_time, arrival_time, base_fare,
                      available_seats)
VALUES (seq_flight_id.NEXTVAL, 'SM303', 2, 3, 4,
        SYSDATE + 12, SYSDATE + 12 + (5/24), 280.00, 250);

-- Passengers
INSERT INTO passengers (passenger_id, full_name, email, phone, passport_number)
VALUES (seq_passenger_id.NEXTVAL, 'Amina Hassan', 'amina.hassan@example.com', '+252611111111', 'P1001');

INSERT INTO passengers (passenger_id, full_name, email, phone, passport_number)
VALUES (seq_passenger_id.NEXTVAL, 'Mohamed Ali', 'mohamed.ali@example.com', '+252622222222', 'P1002');

INSERT INTO passengers (passenger_id, full_name, email, phone, passport_number)
VALUES (seq_passenger_id.NEXTVAL, 'Layla Noor', 'layla.noor@example.com', '+252633333333', 'P1003');

COMMIT;


/*==============================================================================
  DEMONSTRATION
  Exercises every procedure and function in flight_booking_pkg through a
  complete booking lifecycle: availability check, booking, payment,
  manifest reporting, cancellation, and duplicate-cancellation handling.
==============================================================================*/

DECLARE
    v_booking_id_1   bookings.booking_id%TYPE;
    v_ticket_no_1    tickets.ticket_number%TYPE;

    v_booking_id_2   bookings.booking_id%TYPE;
    v_ticket_no_2    tickets.ticket_number%TYPE;

    v_booking_id_3   bookings.booking_id%TYPE;
    v_ticket_no_3    tickets.ticket_number%TYPE;

    v_fare           NUMBER;
    v_seats          NUMBER;
BEGIN
    DBMS_OUTPUT.PUT_LINE('--- STEP 1: Check seats and fare on Flight 1 (SM101) before booking ---');
    v_seats := flight_booking_pkg.get_available_seats(1);
    v_fare  := flight_booking_pkg.calculate_fare(1);
    DBMS_OUTPUT.PUT_LINE('Seats available: ' || v_seats || ' | Current fare: $' || v_fare);

    DBMS_OUTPUT.PUT_LINE('--- STEP 2: Book three passengers onto Flight 1 (SM101) ---');
    flight_booking_pkg.book_ticket(1, 1, '12A', v_booking_id_1, v_ticket_no_1);
    DBMS_OUTPUT.PUT_LINE('Booked Amina Hassan -> Booking ID ' || v_booking_id_1 || ', Ticket ' || v_ticket_no_1);

    flight_booking_pkg.book_ticket(2, 1, '12B', v_booking_id_2, v_ticket_no_2);
    DBMS_OUTPUT.PUT_LINE('Booked Mohamed Ali -> Booking ID ' || v_booking_id_2 || ', Ticket ' || v_ticket_no_2);

    flight_booking_pkg.book_ticket(3, 1, '12C', v_booking_id_3, v_ticket_no_3);
    DBMS_OUTPUT.PUT_LINE('Booked Layla Noor -> Booking ID ' || v_booking_id_3 || ', Ticket ' || v_ticket_no_3);

    DBMS_OUTPUT.PUT_LINE('--- STEP 3: Record payments for each booking ---');
    flight_booking_pkg.make_payment(v_booking_id_1, v_fare, 'CARD');
    flight_booking_pkg.make_payment(v_booking_id_2, v_fare, 'MOBILE_MONEY');
    flight_booking_pkg.make_payment(v_booking_id_3, v_fare, 'CASH');
    DBMS_OUTPUT.PUT_LINE('Payments recorded for all three bookings.');

    DBMS_OUTPUT.PUT_LINE('--- STEP 4: Print passenger manifest for Flight 1 (record + collection demo) ---');
    flight_booking_pkg.print_passenger_manifest(1);

    DBMS_OUTPUT.PUT_LINE('--- STEP 5: Cancel one booking and observe seat restoration ---');
    v_seats := flight_booking_pkg.get_available_seats(1);
    DBMS_OUTPUT.PUT_LINE('Seats available BEFORE cancellation: ' || v_seats);

    flight_booking_pkg.cancel_ticket(v_booking_id_2);

    v_seats := flight_booking_pkg.get_available_seats(1);
    DBMS_OUTPUT.PUT_LINE('Seats available AFTER cancelling Mohamed Ali''s booking: ' || v_seats);

    DBMS_OUTPUT.PUT_LINE('--- STEP 6: Manifest again, showing cancelled passenger removed ---');
    flight_booking_pkg.print_passenger_manifest(1);

    DBMS_OUTPUT.PUT_LINE('--- STEP 7: Attempt to cancel the same booking twice (handled exception) ---');
    BEGIN
        flight_booking_pkg.cancel_ticket(v_booking_id_2);
    EXCEPTION
        WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('Expected error caught: ' || SQLERRM);
    END;

    DBMS_OUTPUT.PUT_LINE('--- DEMO COMPLETE ---');
END;
/
