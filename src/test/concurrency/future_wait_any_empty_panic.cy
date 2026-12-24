_ = Future.wait_any([]Future[int]{}.span())

--cytest: panic
--panic: There are no futures to wait for.
--
--[trace]
--